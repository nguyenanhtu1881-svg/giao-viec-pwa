-- Outside-purchase parts workflow for service advisors and warehouse staff.
begin;

alter table public.profiles
  drop constraint if exists profiles_work_role_check;
alter table public.profiles
  add constraint profiles_work_role_check
  check (work_role in ('unassigned','intake','technician','manager','warehouse'));

alter table public.vehicle_intakes
  add column if not exists outside_parts text[] not null default '{}';

alter table public.vehicle_intakes
  drop constraint if exists vehicle_intakes_outside_parts_check;
alter table public.vehicle_intakes
  add constraint vehicle_intakes_outside_parts_check
  check (
    cardinality(outside_parts) <= 20
    and array_position(outside_parts, null) is null
    and not exists (
      select 1
      from unnest(outside_parts) as part
      where char_length(btrim(part)) = 0 or char_length(btrim(part)) > 120
    )
  );

create or replace function public.update_vehicle_intake_outside_parts(
  p_vehicle_intake_id uuid,
  p_outside_parts text[]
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
  v_parts text[];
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
    raise exception 'Chỉ Admin hoặc CVDV tiếp nhận xe này mới được cập nhật phụ tùng mua ngoài.';
  end if;

  select coalesce(array_agg(distinct btrim(part) order by btrim(part)), '{}'::text[])
    into v_parts
  from unnest(coalesce(p_outside_parts, '{}'::text[])) as part
  where nullif(btrim(part), '') is not null;

  if cardinality(v_parts) > 20
     or exists (select 1 from unnest(v_parts) p where char_length(p) > 120) then
    raise exception 'Tối đa 20 loại phụ tùng, mỗi tên không quá 120 ký tự.';
  end if;

  update public.vehicle_intakes
  set outside_parts = v_parts
  where id = p_vehicle_intake_id;
end;
$function$;

create or replace function public.get_outside_parts_purchase_queue()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  vehicle_model text,
  outside_parts text[],
  advisor_name text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_role text;
  v_work_role text;
begin
  select p.role, p.work_role
    into v_role, v_work_role
  from public.profiles p
  where p.id = v_actor and p.active = true;

  if not found or v_actor is null or not (
    v_role = 'admin'
    or (v_role = 'employee' and v_work_role = 'warehouse')
  ) then
    raise exception 'Chỉ nhân viên kho hoặc Admin được xem danh sách phụ tùng mua ngoài.';
  end if;

  return query
  select i.id, i.plate_number, i.vehicle_model, i.outside_parts,
         coalesce(p.full_name, 'Chưa rõ CVDV')
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and cardinality(i.outside_parts) > 0
  order by i.received_at asc, i.plate_number;
end;
$function$;

revoke all on function public.update_vehicle_intake_outside_parts(uuid,text[]) from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_outside_parts(uuid,text[]) to authenticated;
revoke all on function public.get_outside_parts_purchase_queue() from public, anon, authenticated;
grant execute on function public.get_outside_parts_purchase_queue() to authenticated;

commit;
