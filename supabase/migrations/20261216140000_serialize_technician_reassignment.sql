-- Prevent reassignment from silently interrupting an active technician timer.
begin;

create or replace function public.replace_vehicle_intake_technicians(
  p_vehicle_intake_id uuid,
  p_technician_ids uuid[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_intake_status text;
  v_cleanup_claimed_at timestamptz;
  v_unique_count integer;
  v_active_count integer;
  v_incomplete_count integer;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'admin' and p.active = true
  ) then
    raise exception 'Chỉ Admin đang hoạt động mới được phân công kỹ thuật viên.';
  end if;

  if exists (
    select 1
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
    where supplied.technician_id is null
  ) then
    raise exception 'Danh sách kỹ thuật viên không hợp lệ.';
  end if;

  select count(distinct supplied.technician_id)
    into v_unique_count
  from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id);

  if v_unique_count <> cardinality(coalesce(p_technician_ids, array[]::uuid[])) then
    raise exception 'Không được chọn trùng kỹ thuật viên.';
  end if;

  if exists (
    select 1
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
    left join public.profiles p on p.id = supplied.technician_id
    where p.id is null
       or p.active is not true
       or p.role is distinct from 'employee'
       or p.work_role is distinct from 'technician'
  ) then
    raise exception 'Chỉ được phân công tài khoản kỹ thuật viên đang hoạt động.';
  end if;

  -- Match the technician status RPC lock order (technician profile, then
  -- vehicle intake). This closes the race where an Admin could remove a
  -- technician while a Start request was waiting on the same assignment.
  -- Lock every current and requested technician in stable UUID order so
  -- concurrent reassignments cannot deadlock on overlapping staff members.
  perform p.id
  from public.profiles p
  where p.id in (
    select a.technician_id
    from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.unassigned_at is null
    union
    select supplied.technician_id
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
  )
  order by p.id
  for update;

  select i.status, i.cleanup_claimed_at
    into v_intake_status, v_cleanup_claimed_at
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
  for update;

  if not found then
    raise exception 'Không tìm thấy hồ sơ tiếp nhận xe.';
  end if;

  if v_cleanup_claimed_at is not null then
    raise exception 'Hồ sơ đang được xử lý dọn dữ liệu, không thể thay đổi phân công.';
  end if;

  if v_intake_status = 'closed' then
    raise exception 'Hồ sơ đã đóng, không thể thay đổi phân công.';
  end if;

  -- Never remove an actively working technician: doing so would orphan an open timer
  -- and let the technician start another vehicle while this one is still running.
  if cardinality(coalesce(p_technician_ids, array[]::uuid[])) = 0 then
    if exists (
      select 1
      from public.vehicle_intake_technicians a
      where a.vehicle_intake_id = p_vehicle_intake_id
        and a.unassigned_at is null
        and a.status = 'in_progress'
    ) then
      raise exception 'Không thể gỡ kỹ thuật viên đang làm xe. Vui lòng yêu cầu kỹ thuật viên tạm dừng hoặc hoàn thành trước.';
    end if;
  elsif exists (
    select 1
    from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.unassigned_at is null
      and a.status = 'in_progress'
      and a.technician_id <> all(p_technician_ids)
  ) then
    raise exception 'Không thể gỡ kỹ thuật viên đang làm xe. Vui lòng yêu cầu kỹ thuật viên tạm dừng hoặc hoàn thành trước.';
  end if;

  with prior as (
    select a.technician_id, a.status
    from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.unassigned_at is null
      and not (a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[])))
    for update
  ),
  changed as (
    update public.vehicle_intake_technicians a
    set status = 'cancelled',
        pause_reason = null,
        completed_at = null,
        unassigned_at = now(),
        updated_at = now()
    from prior p
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.technician_id = p.technician_id
    returning a.technician_id
  )
  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, previous_status, new_status, reason
  )
  select p_vehicle_intake_id, p.technician_id, v_actor, 'admin',
         'unassigned', p.status, 'cancelled', 'Admin đã gỡ phân công.'
  from prior p
  join changed c using (technician_id);

  with changed as (
    update public.vehicle_intake_technicians a
    set status = 'assigned',
        pause_reason = null,
        started_at = null,
        completed_at = null,
        unassigned_at = null,
        assigned_by = v_actor,
        updated_at = now()
    where a.vehicle_intake_id = p_vehicle_intake_id
      and a.technician_id = any(coalesce(p_technician_ids, array[]::uuid[]))
      and a.unassigned_at is not null
    returning a.technician_id
  )
  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, previous_status, new_status, reason
  )
  select p_vehicle_intake_id, c.technician_id, v_actor, 'admin',
         'assigned', 'cancelled', 'assigned', 'Admin phân công lại.'
  from changed c;

  with added as (
    insert into public.vehicle_intake_technicians (
      vehicle_intake_id, technician_id, assigned_by
    )
    select p_vehicle_intake_id, supplied.technician_id, v_actor
    from unnest(coalesce(p_technician_ids, array[]::uuid[])) as supplied(technician_id)
    where not exists (
      select 1 from public.vehicle_intake_technicians existing
      where existing.vehicle_intake_id = p_vehicle_intake_id
        and existing.technician_id = supplied.technician_id
    )
    on conflict (vehicle_intake_id, technician_id) do nothing
    returning technician_id
  )
  insert into public.vehicle_intake_technician_events (
    vehicle_intake_id, technician_id, actor_id, actor_role,
    event_type, new_status, reason
  )
  select p_vehicle_intake_id, a.technician_id, v_actor, 'admin',
         'assigned', 'assigned', 'Admin phân công kỹ thuật viên.'
  from added a;

  select count(*), count(*) filter (where a.status <> 'completed')
    into v_active_count, v_incomplete_count
  from public.vehicle_intake_technicians a
  where a.vehicle_intake_id = p_vehicle_intake_id
    and a.unassigned_at is null;

  update public.vehicle_intakes i
  set status = case
        when v_active_count = 0 then 'new'
        when v_incomplete_count = 0 then 'closed'
        else 'assigned'
      end,
      closed_at = case
        when v_active_count > 0 and v_incomplete_count = 0 then coalesce(i.closed_at, now())
        else null
      end
  where i.id = p_vehicle_intake_id;
end;
$function$;

revoke all on function public.replace_vehicle_intake_technicians(uuid, uuid[]) from public, anon, authenticated;
grant execute on function public.replace_vehicle_intake_technicians(uuid, uuid[]) to authenticated;

commit;
