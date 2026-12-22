-- Expose current external-part order details to the responsible advisor
-- and authorized workshop oversight roles; keep the order table private.
begin;
create or replace function public.get_vehicle_intake_external_part_order_status()
returns table (
  vehicle_intake_id uuid,
  part_name text,
  order_price numeric,
  ordered_at timestamptz,
  ordered_by_name text
)
language plpgsql stable security definer set search_path = ''
as $function$
declare v_actor uuid := auth.uid(); v_role text; v_work_role text;
begin
  select p.role,p.work_role into v_role,v_work_role
  from public.profiles p where p.id=v_actor and p.active=true;
  if v_actor is null or not found or not (
    v_role='admin' or (v_role='employee' and v_work_role in ('intake','warehouse','manager'))
  ) then
    raise exception 'Bạn không có quyền xem thông tin đặt hàng phụ tùng.';
  end if;
  return query
  select o.vehicle_intake_id,o.part_name,o.order_price,o.ordered_at,
         coalesce(actor.full_name,'Tài khoản không còn hoạt động')
  from public.vehicle_intake_external_part_orders o
  join public.vehicle_intakes i on i.id=o.vehicle_intake_id
  left join public.profiles actor on actor.id=o.ordered_by
  where o.is_ordered=true and i.status <> 'closed'
    and (v_role='admin' or v_work_role in ('warehouse','manager') or i.received_by=v_actor)
  order by o.ordered_at desc,o.part_name;
end;
$function$;
revoke all on function public.get_vehicle_intake_external_part_order_status() from public,anon,authenticated;
grant execute on function public.get_vehicle_intake_external_part_order_status() to authenticated;
commit;
