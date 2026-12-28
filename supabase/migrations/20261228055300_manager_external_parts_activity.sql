-- Expose auditable external-parts ordering and purchase history to workshop managers.
-- The underlying audit tables remain inaccessible to browser clients.
create or replace function public.get_manager_external_part_activity()
returns table (
  vehicle_intake_id uuid,
  plate_number text,
  part_name text,
  action text,
  order_price numeric,
  actor_name text,
  created_at timestamptz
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
    where p.id=v_actor and p.active=true
      and (p.role='admin' or (p.role='employee' and p.work_role='manager'))
  ) then
    raise exception 'Chỉ Quản lý hoặc Admin đang hoạt động mới được xem lịch sử phụ tùng toàn xưởng.';
  end if;

  return query
  select activity.vehicle_intake_id,activity.plate_number,activity.part_name,
    activity.action,activity.order_price,activity.actor_name,activity.created_at
  from (
    select e.vehicle_intake_id,i.plate_number,e.part_name,e.action,e.order_price,
      coalesce(actor.full_name,'Tài khoản không còn hoạt động') as actor_name,e.created_at
    from public.vehicle_intake_external_part_order_events e
    join public.vehicle_intakes i on i.id=e.vehicle_intake_id
    left join public.profiles actor on actor.id=e.actor_id
    union all
    select e.vehicle_intake_id,i.plate_number,e.part_name,e.action,null::numeric,
      coalesce(actor.full_name,'Tài khoản không còn hoạt động') as actor_name,e.created_at
    from public.vehicle_intake_external_part_events e
    join public.vehicle_intakes i on i.id=e.vehicle_intake_id
    left join public.profiles actor on actor.id=e.actor_id
  ) activity
  order by activity.created_at desc,activity.vehicle_intake_id;
end;
$function$;

revoke all on function public.get_manager_external_part_activity() from public,anon,authenticated;
grant execute on function public.get_manager_external_part_activity() to authenticated;
