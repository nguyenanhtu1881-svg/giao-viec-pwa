-- Advisor urgency / promised delivery time and a safe workshop technician status view.
begin;

alter table public.vehicle_intakes
  add column if not exists is_urgent boolean not null default false,
  add column if not exists expected_delivery_at timestamptz;

create or replace function public.update_vehicle_intake_advisor_details(
  p_vehicle_intake_id uuid,
  p_is_urgent boolean,
  p_expected_delivery_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_role text;
  v_work_role text;
  v_received_by uuid;
begin
  select p.role, p.work_role
    into v_role, v_work_role
  from public.profiles p
  where p.id = v_actor and p.active = true;

  if not found or v_actor is null then
    raise exception 'Tài khoản không hoạt động.';
  end if;

  select i.received_by
    into v_received_by
  from public.vehicle_intakes i
  where i.id = p_vehicle_intake_id
    and i.status <> 'closed'
  for update;

  if not found then
    raise exception 'Không tìm thấy xe đang sửa chữa hoặc hồ sơ đã đóng.';
  end if;

  if not (
    v_role = 'admin'
    or (v_role = 'employee' and v_work_role = 'intake' and v_received_by = v_actor)
  ) then
    raise exception 'Chỉ Admin hoặc cố vấn tiếp nhận xe này mới được cập nhật thông tin giao xe.';
  end if;

  update public.vehicle_intakes
  set is_urgent = coalesce(p_is_urgent, false),
      expected_delivery_at = p_expected_delivery_at
  where id = p_vehicle_intake_id;
end;
$function$;

create or replace function public.get_technician_work_status()
returns table (
  technician_id uuid,
  technician_name text,
  work_status text,
  plate_number text,
  vehicle_model text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor
      and p.active = true
      and (
        p.role = 'admin'
        or (p.role = 'employee' and p.work_role = 'intake')
      )
  ) then
    raise exception 'Chỉ Admin hoặc cố vấn dịch vụ đang hoạt động mới được xem tình trạng kỹ thuật viên.';
  end if;

  return query
  select
    p.id,
    coalesce(p.full_name, 'Kỹ thuật viên'),
    case when a.vehicle_intake_id is null then 'free' else 'busy' end,
    i.plate_number,
    i.vehicle_model
  from public.profiles p
  left join public.vehicle_intake_technicians a
    on a.technician_id = p.id
   and a.unassigned_at is null
   and a.status = 'in_progress'
  left join public.vehicle_intakes i
    on i.id = a.vehicle_intake_id
  where p.role = 'employee'
    and p.work_role = 'technician'
    and p.active = true
  order by p.full_name nulls last, p.id;
end;
$function$;

revoke all on function public.update_vehicle_intake_advisor_details(uuid,boolean,timestamptz) from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_advisor_details(uuid,boolean,timestamptz) to authenticated;
revoke all on function public.get_technician_work_status() from public, anon, authenticated;
grant execute on function public.get_technician_work_status() to authenticated;

commit;
