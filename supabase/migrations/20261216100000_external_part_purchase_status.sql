-- Track external-purchase completion per part, not per vehicle.
alter table public.vehicle_intakes
  add column if not exists external_parts_purchased text[] not null default '{}';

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
  v_purchased text[];
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'intake'
  ) then
    raise exception 'Chỉ cố vấn dịch vụ đang hoạt động mới được cập nhật thông tin xe.';
  end if;
  if v_parts is not null and char_length(v_parts) > 2000 then
    raise exception 'Danh sách phụ tùng không được vượt quá 2.000 ký tự.';
  end if;

  update public.vehicle_intakes i
  set is_urgent = coalesce(p_is_urgent, false),
      expected_delivery_at = p_expected_delivery_at,
      external_parts = v_parts,
      external_parts_purchased = coalesce((
        select array_agg(distinct btrim(old_part))
        from unnest(i.external_parts_purchased) old_part
        where btrim(old_part) <> ''
          and exists (
            select 1 from unnest(string_to_array(replace(coalesce(v_parts,''), E'\r', ''), E'\n')) new_part
            where btrim(new_part) = btrim(old_part)
          )
      ), '{}'::text[])
  where i.id = p_vehicle_intake_id
    and i.received_by = v_actor
    and i.status <> 'closed';
  if not found then
    raise exception 'Không tìm thấy xe thuộc quyền phụ trách hoặc xe đã đóng hồ sơ.';
  end if;
end;
$function$;

drop function if exists public.get_parts_clerk_external_parts_requests();

create function public.get_parts_clerk_external_parts_requests()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  external_parts text,
  external_parts_purchased text[],
  advisor_name text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên kho phụ tùng đang hoạt động mới được xem yêu cầu mua ngoài.';
  end if;
  return query
  select i.id, i.plate_number, i.external_parts,
         i.external_parts_purchased, coalesce(p.full_name, 'Chưa rõ CVDV')
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and i.external_parts is not null and btrim(i.external_parts) <> ''
    and exists (
      select 1
      from unnest(string_to_array(replace(i.external_parts, E'\r', ''), E'\n')) part
      where btrim(part) <> ''
        and not (btrim(part) = any(i.external_parts_purchased))
    )
  order by i.received_at desc;
end;
$function$;

create or replace function public.set_external_part_purchased(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_purchased boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name, ''));
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id = v_actor and p.role = 'employee'
      and p.active = true and p.work_role = 'parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên kho phụ tùng đang hoạt động mới được cập nhật trạng thái mua hàng.';
  end if;
  if v_part = '' or char_length(v_part) > 200 then
    raise exception 'Tên phụ tùng không hợp lệ.';
  end if;

  update public.vehicle_intakes i
  set external_parts_purchased = case
    when coalesce(p_purchased, false) then
      case when v_part = any(i.external_parts_purchased)
        then i.external_parts_purchased
        else array_append(i.external_parts_purchased, v_part) end
    else array_remove(i.external_parts_purchased, v_part)
  end
  where i.id = p_vehicle_intake_id
    and i.status <> 'closed'
    and exists (
      select 1
      from unnest(string_to_array(replace(coalesce(i.external_parts,''), E'\r', ''), E'\n')) part
      where btrim(part) = v_part
    );
  if not found then
    raise exception 'Không tìm thấy phụ tùng trong yêu cầu mua ngoài hoặc xe đã đóng hồ sơ.';
  end if;
end;
$function$;

revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon, authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;
revoke all on function public.set_external_part_purchased(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.set_external_part_purchased(uuid, text, boolean) to authenticated;
revoke all on function public.update_vehicle_intake_advisor_details(uuid, boolean, timestamptz, text) from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_advisor_details(uuid, boolean, timestamptz, text) to authenticated;
