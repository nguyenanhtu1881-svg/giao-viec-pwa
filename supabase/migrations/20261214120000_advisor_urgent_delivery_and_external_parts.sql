-- Advisor repair priority, promised delivery time, and external-parts requests.
-- Parts clerks can read only vehicle rows that contain an outstanding purchase request.

alter table public.profiles
  drop constraint if exists profiles_work_role_check;

alter table public.profiles
  add constraint profiles_work_role_check
  check (work_role in ('unassigned','intake','technician','manager','parts_clerk'));

alter table public.staff_position_slots
  drop constraint if exists staff_position_slots_work_role_check;

alter table public.staff_position_slots
  add constraint staff_position_slots_work_role_check
  check (work_role in ('manager','intake','unassigned','parts_clerk'));

insert into public.staff_position_slots(slot_key,slot_label,account_role,work_role,sort_order)
values ('parts_clerk_1','NV kho phụ tùng','employee','parts_clerk',6)
on conflict (slot_key) do nothing;

alter table public.vehicle_intakes
  add column if not exists is_urgent boolean not null default false,
  add column if not exists expected_delivery_at timestamptz,
  add column if not exists external_parts text;

alter table public.vehicle_intakes
  drop constraint if exists vehicle_intakes_external_parts_length_check;

alter table public.vehicle_intakes
  add constraint vehicle_intakes_external_parts_length_check
  check (external_parts is null or char_length(external_parts) <= 2000);

create index if not exists vehicle_intakes_external_parts_pending_idx
  on public.vehicle_intakes (received_at desc)
  where status <> 'closed'
    and external_parts is not null and btrim(external_parts) <> '';

-- The historical Production baseline may already contain this RPC with an older OUT signature.
-- PostgreSQL cannot change a RETURNS TABLE row type via CREATE OR REPLACE.
drop function if exists public.get_parts_clerk_external_parts_requests();

create function public.get_parts_clerk_external_parts_requests()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  external_parts text,
  advisor_name text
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
    select 1
    from public.profiles p
    where p.id = v_actor
      and p.role = 'employee'
      and p.active = true
      and p.work_role = 'parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên kho phụ tùng đang hoạt động mới được xem yêu cầu mua ngoài.';
  end if;

  return query
  select i.id, i.plate_number, i.external_parts, coalesce(p.full_name, 'Chưa rõ CVDV')
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and i.external_parts is not null
    and btrim(i.external_parts) <> ''
  order by i.received_at desc;
end;
$function$;

revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon, authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

create or replace function public.update_vehicle_intake_advisor_details(
  p_vehicle_intake_id uuid,
  p_is_urgent boolean,
  p_expected_delivery_at timestamptz,
  p_external_parts text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_parts text := nullif(btrim(p_external_parts), '');
begin
  if v_actor is null or not exists (
    select 1
    from public.profiles p
    where p.id = v_actor
      and p.role = 'employee'
      and p.active = true
      and p.work_role = 'intake'
  ) then
    raise exception 'Chỉ cố vấn dịch vụ đang hoạt động mới được cập nhật thông tin xe.';
  end if;

  if v_parts is not null and char_length(v_parts) > 2000 then
    raise exception 'Danh sách phụ tùng không được vượt quá 2.000 ký tự.';
  end if;

  update public.vehicle_intakes i
  set is_urgent = coalesce(p_is_urgent, false),
      expected_delivery_at = p_expected_delivery_at,
      external_parts = v_parts
  where i.id = p_vehicle_intake_id
    and i.received_by = v_actor
    and i.status <> 'closed';

  if not found then
    raise exception 'Không tìm thấy xe thuộc quyền phụ trách hoặc xe đã đóng hồ sơ.';
  end if;
end;
$function$;

revoke all on function public.update_vehicle_intake_advisor_details(uuid, boolean, timestamptz, text)
  from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_advisor_details(uuid, boolean, timestamptz, text)
  to authenticated;
