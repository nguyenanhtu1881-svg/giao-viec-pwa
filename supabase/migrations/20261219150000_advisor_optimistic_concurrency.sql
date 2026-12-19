-- Add compare-and-set protection for advisor edits. Every row mutation advances
-- updated_at, and advisor saves must present the version they last loaded.
begin;

alter table public.vehicle_intakes
  add column if not exists updated_at timestamptz not null default now();

create or replace function public.set_vehicle_intake_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  new.updated_at := clock_timestamp();
  return new;
end;
$function$;

drop trigger if exists vehicle_intakes_set_updated_at on public.vehicle_intakes;
create trigger vehicle_intakes_set_updated_at
before update on public.vehicle_intakes
for each row execute function public.set_vehicle_intake_updated_at();

drop function if exists public.update_vehicle_intake_advisor_details(uuid, boolean, timestamptz, text);

create function public.update_vehicle_intake_advisor_details(
  p_vehicle_intake_id uuid,
  p_expected_updated_at timestamptz,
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
    select 1 from public.profiles p
    where p.id = v_actor
      and p.role = 'employee'
      and p.active = true
      and p.work_role = 'intake'
  ) then
    raise exception 'Chỉ cố vấn dịch vụ đang hoạt động mới được cập nhật thông tin xe.';
  end if;

  if p_expected_updated_at is null then
    raise exception 'Thiếu phiên bản dữ liệu. Vui lòng tải lại hồ sơ trước khi lưu.';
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
            select 1
            from unnest(string_to_array(replace(coalesce(v_parts,''), E'\\r', ''), E'\\n')) new_part
            where btrim(new_part) = btrim(old_part)
          )
      ), '{}'::text[])
  where i.id = p_vehicle_intake_id
    and i.received_by = v_actor
    and i.status <> 'closed'
    and i.updated_at = p_expected_updated_at;

  if not found then
    raise exception 'Dữ liệu xe đã thay đổi hoặc xe không còn thuộc quyền phụ trách. Nội dung chưa được lưu; vui lòng tải lại và đối chiếu.';
  end if;
end;
$function$;

revoke all on function public.update_vehicle_intake_advisor_details(uuid, timestamptz, boolean, timestamptz, text)
  from public, anon, authenticated;
grant execute on function public.update_vehicle_intake_advisor_details(uuid, timestamptz, boolean, timestamptz, text)
  to authenticated;

commit;
