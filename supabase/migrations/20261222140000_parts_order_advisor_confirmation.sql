-- Two-step external-part ordering: parts clerk submits price/time, then the responsible advisor confirms.
begin;

alter table public.vehicle_intake_external_part_orders
  add column if not exists advisor_ordered_at timestamptz,
  add column if not exists advisor_ordered_by uuid references public.profiles(id) on delete set null;

alter table public.vehicle_intake_external_part_order_events
  drop constraint if exists vehicle_intake_external_part_order_events_action_check;
alter table public.vehicle_intake_external_part_order_events
  add constraint vehicle_intake_external_part_order_events_action_check
  check (action in ('ordered','order_undone','advisor_ordered'));

drop function if exists public.set_external_part_ordered(uuid,text,boolean,numeric);
create function public.set_external_part_ordered(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_ordered boolean,
  p_order_price numeric default null,
  p_ordered_at timestamptz default null
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name, ''));
  v_price numeric(14,2) := p_order_price;
  v_ordered_at timestamptz := coalesce(p_ordered_at, now());
  v_parts text;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id=v_actor and p.role='employee' and p.active=true and p.work_role='parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được gửi thông tin đặt hàng.';
  end if;
  if v_part='' or char_length(v_part)>200 then raise exception 'Tên phụ tùng không hợp lệ.'; end if;
  if coalesce(p_ordered,false) and (v_price is null or v_price<=0) then
    raise exception 'Vui lòng nhập giá đặt hàng lớn hơn 0.';
  end if;
  if coalesce(p_ordered,false) and p_ordered_at is null then
    raise exception 'Vui lòng chọn thời gian đặt hàng.';
  end if;
  if not coalesce(p_ordered,false) then v_price:=null; end if;

  perform 1 from public.vehicle_intakes i
  where i.id=p_vehicle_intake_id and i.status<>'closed'
  for update;
  if not found then raise exception 'Không tìm thấy hồ sơ xe đang mở.'; end if;

  select ep.external_parts into v_parts
  from public.vehicle_intake_external_parts ep
  where ep.vehicle_intake_id=p_vehicle_intake_id
  for update;
  if not found or not exists (
    select 1 from unnest(string_to_array(replace(coalesce(v_parts,''), E'\r',''), E'\n')) part
    where btrim(part)=v_part
  ) then raise exception 'Không tìm thấy phụ tùng trong yêu cầu mua ngoài hoặc xe đã đóng hồ sơ.'; end if;

  if coalesce(p_ordered,false) then
    insert into public.vehicle_intake_external_part_orders(
      vehicle_intake_id,part_name,is_ordered,order_price,ordered_at,ordered_by,
      advisor_ordered_at,advisor_ordered_by,updated_at
    ) values(p_vehicle_intake_id,v_part,true,v_price,v_ordered_at,v_actor,null,null,now())
    on conflict(vehicle_intake_id,part_name) do update set
      is_ordered=true,order_price=excluded.order_price,ordered_at=excluded.ordered_at,
      ordered_by=excluded.ordered_by,advisor_ordered_at=null,advisor_ordered_by=null,updated_at=now();
    insert into public.vehicle_intake_external_part_order_events(vehicle_intake_id,part_name,action,order_price,actor_id)
    values(p_vehicle_intake_id,v_part,'ordered',v_price,v_actor);
  else
    update public.vehicle_intake_external_part_orders
    set is_ordered=false,order_price=null,ordered_at=null,ordered_by=null,
        advisor_ordered_at=null,advisor_ordered_by=null,updated_at=now()
    where vehicle_intake_id=p_vehicle_intake_id and part_name=v_part and is_ordered=true;
    if not found then raise exception 'Phụ tùng chưa được gửi đặt hàng hoặc trạng thái đã thay đổi.'; end if;
    insert into public.vehicle_intake_external_part_order_events(vehicle_intake_id,part_name,action,actor_id)
    values(p_vehicle_intake_id,v_part,'order_undone',v_actor);
  end if;
end;
$function$;
revoke all on function public.set_external_part_ordered(uuid,text,boolean,numeric,timestamptz) from public,anon,authenticated;
grant execute on function public.set_external_part_ordered(uuid,text,boolean,numeric,timestamptz) to authenticated;

create or replace function public.confirm_external_part_order_by_advisor(
  p_vehicle_intake_id uuid,
  p_part_name text
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name,''));
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id=v_actor and p.role='employee' and p.active=true and p.work_role='intake'
  ) then
    raise exception 'Chỉ CVDV đang hoạt động mới được xác nhận đặt hàng.';
  end if;
  if v_part='' or char_length(v_part)>200 then raise exception 'Tên phụ tùng không hợp lệ.'; end if;
  perform 1 from public.vehicle_intakes i
  where i.id=p_vehicle_intake_id and i.received_by=v_actor and i.status<>'closed'
  for update;
  if not found then raise exception 'Xe không thuộc quyền phụ trách hoặc đã đóng hồ sơ.'; end if;
  update public.vehicle_intake_external_part_orders
  set advisor_ordered_at=now(),advisor_ordered_by=v_actor,updated_at=now()
  where vehicle_intake_id=p_vehicle_intake_id and part_name=v_part
    and is_ordered=true and advisor_ordered_at is null;
  if not found then raise exception 'Yêu cầu đã được xác nhận hoặc trạng thái đã thay đổi.'; end if;
  insert into public.vehicle_intake_external_part_order_events(vehicle_intake_id,part_name,action,order_price,actor_id)
  select vehicle_intake_id,part_name,'advisor_ordered',order_price,v_actor
  from public.vehicle_intake_external_part_orders
  where vehicle_intake_id=p_vehicle_intake_id and part_name=v_part;
end;
$function$;
revoke all on function public.confirm_external_part_order_by_advisor(uuid,text) from public,anon,authenticated;
grant execute on function public.confirm_external_part_order_by_advisor(uuid,text) to authenticated;

create or replace function public.get_parts_clerk_external_parts_requests()
returns table (
  vehicle_intake_id uuid, plate_number text, external_parts text,
  external_parts_purchased text[], advisor_name text, received_at timestamptz,
  purchase_events jsonb, order_records jsonb
)
language plpgsql stable security definer set search_path = ''
as $function$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p where p.id=v_actor and p.role='employee'
      and p.active=true and p.work_role='parts_clerk'
  ) then raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được xem yêu cầu mua ngoài.'; end if;
  return query
  select i.id,i.plate_number,ep.external_parts,ep.external_parts_purchased,
    coalesce(p.full_name,'Chưa rõ CVDV'),i.received_at,
    coalesce((
      select jsonb_agg(jsonb_build_object('part_name',e.part_name,'action',e.action,
        'actor_name',coalesce(actor.full_name,'Tài khoản không còn hoạt động'),'created_at',e.created_at)
        order by e.created_at desc,e.id desc)
      from public.vehicle_intake_external_part_events e
      left join public.profiles actor on actor.id=e.actor_id where e.vehicle_intake_id=i.id
    ),'[]'::jsonb),
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'part_name',o.part_name,'is_ordered',o.is_ordered,'order_price',o.order_price,
        'ordered_at',o.ordered_at,'ordered_by_name',coalesce(ordered_by.full_name,'Tài khoản không còn hoạt động'),
        'advisor_ordered_at',o.advisor_ordered_at,
        'advisor_ordered_by_name',coalesce(advisor.full_name,'')
      ) order by o.part_name)
      from public.vehicle_intake_external_part_orders o
      left join public.profiles ordered_by on ordered_by.id=o.ordered_by
      left join public.profiles advisor on advisor.id=o.advisor_ordered_by
      where o.vehicle_intake_id=i.id and o.is_ordered=true
    ),'[]'::jsonb)
  from public.vehicle_intakes i
  join public.vehicle_intake_external_parts ep on ep.vehicle_intake_id=i.id
  left join public.profiles p on p.id=i.received_by
  where i.status<>'closed' and ep.external_parts is not null and btrim(ep.external_parts)<>''
    and exists(select 1 from unnest(string_to_array(replace(ep.external_parts,E'\r',''),E'\n')) part where btrim(part)<>'')
  order by i.received_at desc;
end;
$function$;
revoke all on function public.get_parts_clerk_external_parts_requests() from public,anon,authenticated;
grant execute on function public.get_parts_clerk_external_parts_requests() to authenticated;

drop function if exists public.get_vehicle_intake_external_part_order_status();
create function public.get_vehicle_intake_external_part_order_status()
returns table (
  vehicle_intake_id uuid, part_name text, order_price numeric, ordered_at timestamptz,
  ordered_by_name text, advisor_ordered_at timestamptz, advisor_ordered_by_name text
)
language plpgsql stable security definer set search_path = ''
as $function$
declare v_actor uuid:=auth.uid(); v_role text; v_work_role text;
begin
  select p.role,p.work_role into v_role,v_work_role from public.profiles p
  where p.id=v_actor and p.active=true;
  if v_actor is null or not found or not (
    v_role='admin' or (v_role='employee' and v_work_role in ('intake','warehouse','manager'))
  ) then raise exception 'Bạn không có quyền xem thông tin đặt hàng phụ tùng.'; end if;
  return query
  select o.vehicle_intake_id,o.part_name,o.order_price,o.ordered_at,
    coalesce(ordered_by.full_name,'Tài khoản không còn hoạt động'),
    o.advisor_ordered_at,coalesce(advisor.full_name,'')
  from public.vehicle_intake_external_part_orders o
  join public.vehicle_intakes i on i.id=o.vehicle_intake_id
  left join public.profiles ordered_by on ordered_by.id=o.ordered_by
  left join public.profiles advisor on advisor.id=o.advisor_ordered_by
  where o.is_ordered=true and i.status<>'closed'
    and (v_role='admin' or v_work_role in ('warehouse','manager') or i.received_by=v_actor)
  order by o.ordered_at desc,o.part_name;
end;
$function$;
revoke all on function public.get_vehicle_intake_external_part_order_status() from public,anon,authenticated;
grant execute on function public.get_vehicle_intake_external_part_order_status() to authenticated;

-- Do not allow the clerk to mark an advisor-submitted order as purchased
-- until the responsible advisor has confirmed the order.
create or replace function public.set_external_part_purchased(
  p_vehicle_intake_id uuid,
  p_part_name text,
  p_purchased boolean
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_part text := btrim(coalesce(p_part_name, ''));
  v_action text := case when coalesce(p_purchased, false) then 'purchased' else 'purchase_undone' end;
begin
  if v_actor is null or not exists (
    select 1 from public.profiles p
    where p.id=v_actor and p.role='employee' and p.active=true and p.work_role='parts_clerk'
  ) then
    raise exception 'Chỉ nhân viên phụ tùng đang hoạt động mới được cập nhật trạng thái mua hàng.';
  end if;
  if v_part='' or char_length(v_part)>200 then raise exception 'Tên phụ tùng không hợp lệ.'; end if;

  perform 1 from public.vehicle_intakes i
  where i.id=p_vehicle_intake_id and i.status<>'closed'
  for update;
  if not found then raise exception 'Không tìm thấy hồ sơ xe đang mở.'; end if;

  if coalesce(p_purchased,false) and exists (
    select 1 from public.vehicle_intake_external_part_orders o
    where o.vehicle_intake_id=p_vehicle_intake_id and o.part_name=v_part
      and o.is_ordered=true and o.advisor_ordered_at is null
  ) then
    raise exception 'Đơn đặt hàng đang chờ CVDV xác nhận. Chưa thể xác nhận đã mua.';
  end if;

  update public.vehicle_intake_external_parts ep
  set external_parts_purchased=case
    when coalesce(p_purchased,false) then
      case when v_part=any(ep.external_parts_purchased)
        then ep.external_parts_purchased else array_append(ep.external_parts_purchased,v_part) end
    else array_remove(ep.external_parts_purchased,v_part)
  end,
  updated_at=clock_timestamp()
  from public.vehicle_intakes i
  where ep.vehicle_intake_id=p_vehicle_intake_id and i.id=ep.vehicle_intake_id
    and i.status<>'closed'
    and exists (
      select 1 from unnest(string_to_array(replace(coalesce(ep.external_parts,''),E'\r',''),E'\n')) part
      where btrim(part)=v_part
    )
    and (coalesce(p_purchased,false) is distinct from (v_part=any(ep.external_parts_purchased)));

  if not found then
    raise exception 'Không tìm thấy phụ tùng cần cập nhật hoặc trạng thái đã được thay đổi ở thao tác khác.';
  end if;

  insert into public.vehicle_intake_external_part_events(vehicle_intake_id,part_name,action,actor_id)
  values(p_vehicle_intake_id,v_part,v_action,v_actor);
end;
$function$;
revoke all on function public.set_external_part_purchased(uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.set_external_part_purchased(uuid,text,boolean) to authenticated;

commit;
