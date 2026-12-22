-- Regression coverage for external part ordering, price capture and role boundaries.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('92000000-0000-0000-0000-000000000001','authenticated','authenticated','order-clerk@example.invalid','',now(),'{}','{}'),
  ('92000000-0000-0000-0000-000000000002','authenticated','authenticated','order-outsider@example.invalid','',now(),'{}','{}'),
  ('92000000-0000-0000-0000-000000000003','authenticated','authenticated','order-advisor@example.invalid','',now(),'{}','{}');

insert into public.profiles(id,full_name,email,role,active,work_role)
values
  ('92000000-0000-0000-0000-000000000001','Order Test Clerk','order-clerk@example.invalid','employee',true,'parts_clerk'),
  ('92000000-0000-0000-0000-000000000002','Order Test Outsider','order-outsider@example.invalid','employee',true,'unassigned'),
  ('92000000-0000-0000-0000-000000000003','Order Test Advisor','order-advisor@example.invalid','employee',true,'intake')
on conflict (id) do update set full_name=excluded.full_name,email=excluded.email,active=excluded.active,work_role=excluded.work_role,role=excluded.role;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('92000000-0000-0000-0000-000000000010','50H-92010','order-test/vehicle.jpg',1,
   '92000000-0000-0000-0000-000000000003',now());

insert into public.vehicle_intake_external_parts(
  vehicle_intake_id,external_parts,external_parts_purchased
) values (
  '92000000-0000-0000-0000-000000000010',E'Lọc dầu\nDây curoa','{}'::text[]
);

set local role authenticated;
select set_config('request.jwt.claim.sub','92000000-0000-0000-0000-000000000001',true);

-- Ordering requires a positive price and persists actor/time/price in the queue.
do $order_requires_price$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_ordered(
      '92000000-0000-0000-0000-000000000010','Lọc dầu',true,null
    );
  exception when others then v_denied := true;
  end;
  if not v_denied then raise exception 'Ordering without a price must be rejected.'; end if;
end
$order_requires_price$;

select public.set_external_part_ordered(
  '92000000-0000-0000-0000-000000000010','Lọc dầu',true,125000,now()-interval '1 hour'
);

do $order_saved$
begin
  if not exists (
    select 1 from public.get_parts_clerk_external_parts_requests()
    where vehicle_intake_id='92000000-0000-0000-0000-000000000010'
      and exists (
        select 1 from jsonb_array_elements(order_records) item
        where item->>'part_name'='Lọc dầu'
          and item->>'is_ordered'='true'
          and (item->>'order_price')::numeric=125000
          and nullif(item->>'ordered_at','') is not null
          and item->>'ordered_by_name'='Order Test Clerk'
      )
  ) then raise exception 'Order status must expose price, timestamp and actor.'; end if;
end
$order_saved$;

-- The clerk cannot purchase an order until the responsible advisor confirms it.
do $purchase_waits_for_advisor$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_purchased(
      '92000000-0000-0000-0000-000000000010','Lọc dầu',true
    );
  exception when others then v_denied := true;
  end;
  if not v_denied then raise exception 'An unconfirmed order must not be marked purchased.'; end if;
end
$purchase_waits_for_advisor$;

-- Only the advisor responsible for this vehicle can confirm the submitted order.
select set_config('request.jwt.claim.sub','92000000-0000-0000-0000-000000000003',true);
select public.confirm_external_part_order_by_advisor(
  '92000000-0000-0000-0000-000000000010','Lọc dầu'
);
do $advisor_confirmation_saved$
begin
  if not exists (
    select 1 from public.get_vehicle_intake_external_part_order_status()
    where vehicle_intake_id='92000000-0000-0000-0000-000000000010'
      and part_name='Lọc dầu'
      and advisor_ordered_at is not null
      and advisor_ordered_by_name='Order Test Advisor'
  ) then raise exception 'Advisor confirmation must be visible to the responsible advisor.'; end if;
end
$advisor_confirmation_saved$;

-- After the advisor confirmation, the clerk can record the actual purchase.
select set_config('request.jwt.claim.sub','92000000-0000-0000-0000-000000000001',true);
select public.set_external_part_purchased(
  '92000000-0000-0000-0000-000000000010','Lọc dầu',true
);
do $ordered_then_purchased$
begin
  if not exists (
    select 1 from public.get_parts_clerk_external_parts_requests()
    where vehicle_intake_id='92000000-0000-0000-0000-000000000010'
      and 'Lọc dầu'=any(external_parts_purchased)
      and exists (
        select 1 from jsonb_array_elements(order_records) item
        where item->>'part_name'='Lọc dầu' and item->>'is_ordered'='true'
      )
  ) then raise exception 'Purchase must not erase the order record.'; end if;
end
$ordered_then_purchased$;

-- An ordinary employee cannot place or cancel orders.
select set_config('request.jwt.claim.sub','92000000-0000-0000-0000-000000000002',true);
do $order_role_guard$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_ordered(
      '92000000-0000-0000-0000-000000000010','Dây curoa',true,50000
    );
  exception when others then v_denied := true;
  end;
  if not v_denied then raise exception 'Non-parts-clerk user unexpectedly placed an order.'; end if;
end
$order_role_guard$;

reset role;

-- Removing a requested part prunes only its current order state, retaining audit history.
update public.vehicle_intake_external_parts
set external_parts='Dây curoa'
where vehicle_intake_id='92000000-0000-0000-0000-000000000010';

do $removed_part_order_pruned$
begin
  if exists (
    select 1 from public.vehicle_intake_external_part_orders
    where vehicle_intake_id='92000000-0000-0000-0000-000000000010'
      and part_name='Lọc dầu'
  ) then
    raise exception 'Removing a requested part must prune its active order state.';
  end if;
  if not exists (
    select 1 from public.vehicle_intake_external_part_order_events
    where vehicle_intake_id='92000000-0000-0000-0000-000000000010'
      and part_name='Lọc dầu' and action='ordered'
  ) then
    raise exception 'Removing a requested part must not erase its order audit history.';
  end if;
end
$removed_part_order_pruned$;

rollback;
