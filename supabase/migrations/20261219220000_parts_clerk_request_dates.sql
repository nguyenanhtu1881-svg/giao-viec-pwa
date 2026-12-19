-- Include the vehicle intake timestamp in the parts clerk's two queues.
begin;

drop function if exists public.get_parts_clerk_external_parts_requests();

create function public.get_parts_clerk_external_parts_requests()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  external_parts text,
  external_parts_purchased text[],
  advisor_name text,
  received_at timestamptz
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
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được xem yêu cầu mua ngoài.';
  end if;

  return query
  select i.id, i.plate_number, i.external_parts,
         i.external_parts_purchased, coalesce(p.full_name, 'Chưa rõ CVDV'),
         i.received_at
  from public.vehicle_intakes i
  left join public.profiles p on p.id = i.received_by
  where i.status <> 'closed'
    and i.external_parts is not null and btrim(i.external_parts) <> ''
    and exists (
      select 1
      from unnest(string_to_array(replace(i.external_parts, E'\\r', ''), E'\\n')) part
      where btrim(part) <> ''
    )
  order by i.received_at desc;
end;
$function$;

revoke all on function public.get_parts_clerk_external_parts_requests() from public, anon, authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

commit;
