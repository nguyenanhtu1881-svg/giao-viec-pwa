-- Let an Admin explicitly dispatch a working technician to another vehicle.
-- The old vehicle remains assigned but is paused with an auditable reason, so
-- the technician can see why the timer stopped and may resume it later.
begin;

create or replace function public.admin_dispatch_vehicle_intake_technicians(
  p_vehicle_intake_id uuid,
  p_technician_ids uuid[],
  p_confirm_active_dispatch boolean default false
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_active_count integer;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'admin' and p.active = true
  ) then
    raise exception 'Chỉ Admin đang hoạt động mới được điều động kỹ thuật viên.';
  end if;

  if exists (
    select 1 from unnest(coalesce(p_technician_ids, array[]::uuid[])) supplied(technician_id)
    where supplied.technician_id is null
  ) then
    raise exception 'Danh sách kỹ thuật viên không hợp lệ.';
  end if;

  if (select count(distinct technician_id)
      from unnest(coalesce(p_technician_ids, array[]::uuid[])) supplied(technician_id))
     <> cardinality(coalesce(p_technician_ids, array[]::uuid[])) then
    raise exception 'Không được chọn trùng kỹ thuật viên.';
  end if;

  if exists (
    select 1
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) supplied(technician_id)
    left join public.profiles p on p.id = supplied.technician_id
    where p.id is null or p.active is not true
       or p.role is distinct from 'employee'
       or p.work_role is distinct from 'technician'
  ) then
    raise exception 'Chỉ được điều động kỹ thuật viên đang hoạt động.';
  end if;

  -- Follow the same lock order as the technician status RPC: profiles first,
  -- then vehicle rows. This makes the confirmation safe against concurrent
  -- starts from another device.
  perform p.id
  from public.profiles p
  where p.id in (
    select a.technician_id
    from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.unassigned_at is null
    union
    select unnest(coalesce(p_technician_ids, array[]::uuid[]))
  )
  order by p.id
  for update;

  perform i.id
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
     or i.id in (
       select a.vehicle_intake_id
       from public.vehicle_intake_technicians a
       where a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[]))
         and a.vehicle_intake_id <> p_vehicle_intake_id
         and a.unassigned_at is null
         and a.status = 'in_progress'
     )
  order by i.id
  for update;

  if not exists (
    select 1 from public.vehicle_intakes i
    where i.id = p_vehicle_intake_id
      and i.status <> 'closed'
      and i.cleanup_claimed_at is null
  ) then
    raise exception 'Không tìm thấy hồ sơ xe hoặc hồ sơ đã đóng/đang dọn dữ liệu.';
  end if;

  select count(*) into v_active_count
  from public.vehicle_intake_technicians a
  where a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[]))
    and a.vehicle_intake_id <> p_vehicle_intake_id
    and a.unassigned_at is null
    and a.status = 'in_progress';

  if v_active_count > 0 and p_confirm_active_dispatch is not true then
    raise exception 'Có kỹ thuật viên đang làm xe khác. Cần xác nhận điều động trước khi tiếp tục.';
  end if;

  if v_active_count > 0 then
    with active as (
      select a.vehicle_intake_id, a.technician_id, a.status as previous_status
      from public.vehicle_intake_technicians a
      where a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[]))
        and a.vehicle_intake_id <> p_vehicle_intake_id
        and a.unassigned_at is null
        and a.status = 'in_progress'
      for update
    ),
    paused as (
      update public.vehicle_intake_technicians a
      set status = 'paused',
          pause_reason = 'Quản lý điều động',
          updated_at = now()
      from active x
      where a.vehicle_intake_id = x.vehicle_intake_id
        and a.technician_id = x.technician_id
        and a.unassigned_at is null
      returning a.vehicle_intake_id, a.technician_id
    )
    insert into public.vehicle_intake_technician_events (
      vehicle_intake_id, technician_id, actor_id, actor_role,
      event_type, previous_status, new_status, reason
    )
    select x.vehicle_intake_id, x.technician_id, v_actor, 'admin',
           'paused', x.previous_status, 'paused', 'Quản lý điều động'
    from active x
    join paused p using (vehicle_intake_id, technician_id);
  end if;

  perform public.replace_vehicle_intake_technicians(
    p_vehicle_intake_id,
    coalesce(p_technician_ids, array[]::uuid[])
  );
end;
$function$;

revoke all on function public.admin_dispatch_vehicle_intake_technicians(uuid, uuid[], boolean) from public, anon, authenticated;
grant execute on function public.admin_dispatch_vehicle_intake_technicians(uuid, uuid[], boolean) to authenticated;

commit;
