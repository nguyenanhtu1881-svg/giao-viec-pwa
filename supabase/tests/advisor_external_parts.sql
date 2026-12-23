-- Regression coverage for advisor repair metadata and parts-clerk visibility.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('91000000-0000-0000-0000-000000000001','authenticated','authenticated','parts-test-advisor@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000002','authenticated','authenticated','parts-test-clerk@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000003','authenticated','authenticated','parts-test-outsider@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000004','authenticated','authenticated','parts-test-second-advisor@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000005','authenticated','authenticated','parts-test-disabled-clerk@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000006','authenticated','authenticated','parts-test-disabled-advisor@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000007','authenticated','authenticated','parts-test-technician@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,role,active,work_role) values
  ('91000000-0000-0000-0000-000000000001','Parts Test Advisor','parts-test-advisor@example.invalid','employee',true,'intake'),
  ('91000000-0000-0000-0000-000000000002','Parts Test Clerk','parts-test-clerk@example.invalid','employee',true,'parts_clerk'),
  ('91000000-0000-0000-0000-000000000003','Parts Test Outsider','parts-test-outsider@example.invalid','employee',true,'unassigned'),
  ('91000000-0000-0000-0000-000000000004','Parts Test Second Advisor','parts-test-second-advisor@example.invalid','employee',true,'intake'),
  ('91000000-0000-0000-0000-000000000005','Disabled Parts Clerk','parts-test-disabled-clerk@example.invalid','employee',false,'parts_clerk'),
  ('91000000-0000-0000-0000-000000000006','Disabled Advisor','parts-test-disabled-advisor@example.invalid','employee',false,'intake'),
  ('91000000-0000-0000-0000-000000000007','Parts Isolation Technician','parts-test-technician@example.invalid','employee',true,'technician')
on conflict (id) do update set
  full_name=excluded.full_name,email=excluded.email,role=excluded.role,
  active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('91000000-0000-0000-0000-000000000010','50H-91010','parts-test/vehicle.jpg',1,
   '91000000-0000-0000-0000-000000000001',now()),
  ('91000000-0000-0000-0000-000000000011','50H-91011','parts-test/vehicle-2.jpg',1,
   '91000000-0000-0000-0000-000000000001',now()),
  ('91000000-0000-0000-0000-000000000012','50H-91012','parts-test/vehicle-3.jpg',1,
   '91000000-0000-0000-0000-000000000004',now());

update public.vehicle_intakes
set status='closed'
where id='91000000-0000-0000-0000-000000000011';

set local role authenticated;
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
select public.update_vehicle_intake_advisor_details(
  '91000000-0000-0000-0000-000000000010',
  (select updated_at from public.vehicle_intakes where id='91000000-0000-0000-0000-000000000010'),
  true,
  now() + interval '3 hours',
  E'Lọc dầu động cơ\nDây curoa'
);

do $advisor_saved$
declare v_urgent boolean; v_parts text; v_delivery timestamptz;
begin
  select is_urgent,expected_delivery_at
    into v_urgent,v_delivery
  from public.vehicle_intakes
  where id='91000000-0000-0000-0000-000000000010';
  select external_parts into v_parts
  from public.vehicle_intake_external_parts
  where vehicle_intake_id='91000000-0000-0000-0000-000000000010';
  if not v_urgent or v_parts <> E'Lọc dầu động cơ\nDây curoa'
     or v_delivery is null then
    raise exception 'Advisor repair details were not saved correctly.';
  end if;
end
$advisor_saved$;

-- Direct SELECT on the isolated table follows the same CVDV ownership boundary.
do $advisor_external_parts_rls$
declare v_own integer; v_other integer;
begin
  select count(*) into v_own
  from public.vehicle_intake_external_parts
  where vehicle_intake_id='91000000-0000-0000-0000-000000000010';
  select count(*) into v_other
  from public.vehicle_intake_external_parts
  where vehicle_intake_id='91000000-0000-0000-0000-000000000012';
  if v_own <> 1 or v_other <> 0 then
    raise exception 'CVDV external-parts table access must be limited to owned vehicles; own=%, other=%',v_own,v_other;
  end if;
end
$advisor_external_parts_rls$;

-- An advisor cannot modify a vehicle received by another advisor.
do $advisor_ownership$
declare v_denied boolean := false;
begin
  begin
    perform public.update_vehicle_intake_advisor_details(
      '91000000-0000-0000-0000-000000000012',
      (select updated_at from public.vehicle_intakes where id='91000000-0000-0000-0000-000000000012'),
      false,null,'Phụ tùng không thuộc xe của tôi'
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'An advisor unexpectedly modified another advisor vehicle.';
  end if;
end
$advisor_ownership$;

-- A closed vehicle must not accept further advisor edits.
do $advisor_closed$
declare v_denied boolean := false;
begin
  begin
    perform public.update_vehicle_intake_advisor_details(
      '91000000-0000-0000-0000-000000000011',
      (select updated_at from public.vehicle_intakes where id='91000000-0000-0000-0000-000000000011'),
      false,null,'Phụ tùng cho xe đã đóng'
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'An advisor unexpectedly modified a closed vehicle.';
  end if;
end
$advisor_closed$;

-- The parts clerk sees only vehicles with non-empty external-parts requests.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);
do $parts_clerk_visibility$
declare v_visible integer;
begin
  select count(*) into v_visible
  from public.get_parts_clerk_external_parts_requests()
  where vehicle_intake_id in (
    '91000000-0000-0000-0000-000000000010',
    '91000000-0000-0000-0000-000000000011'
  );
  if v_visible <> 1 then
    raise exception 'Parts clerk should see exactly one vehicle with an external-parts request, got %.',v_visible;
  end if;
  if not exists (
    select 1 from public.get_parts_clerk_external_parts_requests()
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and advisor_name='Parts Test Advisor'
  ) then
    raise exception 'Parts clerk response must include the responsible advisor name.';
  end if;
end
$parts_clerk_visibility$;

-- The parts clerk must use the narrow queue RPC, not direct table access;
-- authenticated clients must not receive INSERT/UPDATE/DELETE privileges.
do $parts_clerk_table_isolation$
declare v_direct_visible integer;
begin
  select count(*) into v_direct_visible
  from public.vehicle_intake_external_parts
  where vehicle_intake_id='91000000-0000-0000-0000-000000000010';
  if v_direct_visible <> 0 then
    raise exception 'Parts clerk unexpectedly read the isolated table directly.';
  end if;
  if has_table_privilege(current_user,'public.vehicle_intake_external_parts','INSERT')
     or has_table_privilege(current_user,'public.vehicle_intake_external_parts','UPDATE')
     or has_table_privilege(current_user,'public.vehicle_intake_external_parts','DELETE') then
    raise exception 'Authenticated clients must not directly mutate the isolated parts table.';
  end if;
end
$parts_clerk_table_isolation$;

-- The parts clerk records an order; only the owning advisor and
-- authorized oversight roles may read the price/time/actor summary.
select public.set_external_part_ordered(
  '91000000-0000-0000-0000-000000000010','Lọc dầu động cơ',true,125000,now()
);
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
do $advisor_order_visibility$
declare v_rows integer; v_price numeric; v_actor text; v_time timestamptz;
begin
  select count(*),max(order_price),max(ordered_by_name),max(ordered_at)
    into v_rows,v_price,v_actor,v_time
  from public.get_vehicle_intake_external_part_order_status()
  where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
    and part_name='Lọc dầu động cơ';
  if v_rows<>1 or v_price<>125000 or v_actor<>'Parts Test Clerk' or v_time is null then
    raise exception 'Owning advisor must see order price, timestamp and actor: %, %, %, %.',v_rows,v_price,v_actor,v_time;
  end if;
end
$advisor_order_visibility$;
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000004',true);
do $other_advisor_order_visibility$
declare v_rows integer;
begin
  select count(*) into v_rows from public.get_vehicle_intake_external_part_order_status()
  where vehicle_intake_id='91000000-0000-0000-0000-000000000010';
  if v_rows<>0 then raise exception 'Unrelated advisor can see another advisor order details.'; end if;
end
$other_advisor_order_visibility$;
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);

-- The warehouse can mark one requested item as purchased without closing
-- the other items on the same vehicle. A parts-clerk order must first be
-- explicitly approved by the owning advisor.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
select public.confirm_external_part_order_by_advisor(
  '91000000-0000-0000-0000-000000000010','Lọc dầu động cơ'
);
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);
select public.set_external_part_purchased(
  '91000000-0000-0000-0000-000000000010','Lọc dầu động cơ',true
);
do $parts_clerk_partial_purchase$
begin
  if not exists (
    select 1 from public.get_parts_clerk_external_parts_requests()
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and 'Lọc dầu động cơ' = any(external_parts_purchased)
      and not ('Dây curoa' = any(external_parts_purchased))
      and jsonb_array_length(purchase_events)=1
      and purchase_events->0->>'part_name'='Lọc dầu động cơ'
      and purchase_events->0->>'action'='purchased'
      and nullif(purchase_events->0->>'created_at','') is not null
      and purchase_events->0->>'actor_name'='Parts Test Clerk'
  ) then
    raise exception 'Purchase action must include an auditable timestamp and actor for the individual part.';
  end if;
end
$parts_clerk_partial_purchase$;

-- The second requested part follows the same order-and-approval gate.
select public.set_external_part_ordered(
  '91000000-0000-0000-0000-000000000010','Dây curoa',true,95000,now()
);
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
select public.confirm_external_part_order_by_advisor(
  '91000000-0000-0000-0000-000000000010','Dây curoa'
);
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);
select public.set_external_part_purchased(
  '91000000-0000-0000-0000-000000000010','Dây curoa',true
);
do $parts_clerk_all_purchased$
begin
  if not exists (
    select 1 from public.get_parts_clerk_external_parts_requests()
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and 'Lọc dầu động cơ' = any(external_parts_purchased)
      and 'Dây curoa' = any(external_parts_purchased)
  ) then
    raise exception 'The purchased-items tab must retain a vehicle after every requested part is purchased.';
  end if;
end
$parts_clerk_all_purchased$;

-- The advisor must still see the vehicle and every purchased item after the
-- parts clerk queue has moved those items to its purchased tab.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
do $advisor_sees_fully_purchased_parts$
begin
  if not exists (
    select 1 from public.vehicle_intake_external_parts
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and 'Lọc dầu động cơ' = any(external_parts_purchased)
      and 'Dây curoa' = any(external_parts_purchased)
  ) then
    raise exception 'The advisor must retain visibility of all purchased items after the warehouse queue is cleared.';
  end if;
end
$advisor_sees_fully_purchased_parts$;
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);

-- Editing the request must preserve purchase status for unchanged parts,
-- while dropping status for removed parts.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
select public.update_vehicle_intake_advisor_details(
  '91000000-0000-0000-0000-000000000010',
  (select updated_at from public.vehicle_intakes where id='91000000-0000-0000-0000-000000000010'),
  true,
  now() + interval '4 hours',
  E'Dây curoa\nLọc gió'
);
do $advisor_edit_parts_preserves_status$
begin
  if not exists (
    select 1 from public.vehicle_intake_external_parts
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and 'Dây curoa' = any(external_parts_purchased)
      and not ('Lọc dầu động cơ' = any(external_parts_purchased))
      and not ('Lọc gió' = any(external_parts_purchased))
  ) then
    raise exception 'Editing external-parts list did not preserve only the unchanged purchased item.';
  end if;
end
$advisor_edit_parts_preserves_status$;

-- A removed item must no longer be markable as purchased.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);
do $removed_part_rejected$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_purchased(
      '91000000-0000-0000-0000-000000000010','Lọc dầu động cơ',true
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'Warehouse unexpectedly updated a part removed from the request.';
  end if;
end
$removed_part_rejected$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
do $advisor_sees_purchase_status$
begin
  if not exists (
    select 1 from public.vehicle_intake_external_parts
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and 'Dây curoa' = any(external_parts_purchased)
      and not ('Lọc dầu động cơ' = any(external_parts_purchased))
      and not ('Lọc gió' = any(external_parts_purchased))
  ) then
    raise exception 'The responsible advisor cannot see the purchased-parts status.';
  end if;
end
$advisor_sees_purchase_status$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);

-- Allow the warehouse to correct an accidental purchase confirmation.
select public.set_external_part_purchased(
  '91000000-0000-0000-0000-000000000010','Dây curoa',false
);
do $purchase_status_reopened$
begin
  if not exists (
    select 1 from public.get_parts_clerk_external_parts_requests()
    where vehicle_intake_id='91000000-0000-0000-0000-000000000010'
      and not ('Dây curoa' = any(external_parts_purchased))
      and exists (
        select 1 from jsonb_array_elements(purchase_events) event
        where event->>'part_name'='Dây curoa'
          and event->>'action'='purchase_undone'
          and nullif(event->>'created_at','') is not null
          and event->>'actor_name'='Parts Test Clerk'
      )
  ) then
    raise exception 'Undo action must retain its own timestamp and actor in purchase history.';
  end if;
end
$purchase_status_reopened$;
select public.set_external_part_purchased(
  '91000000-0000-0000-0000-000000000010','Dây curoa',true
);

-- The parts clerk must not receive direct table access; only the narrow RPC is allowed.
do $parts_clerk_direct_access$
declare v_visible integer;
begin
  select count(*) into v_visible
  from public.vehicle_intakes
  where id in (
    '91000000-0000-0000-0000-000000000010',
    '91000000-0000-0000-0000-000000000011',
    '91000000-0000-0000-0000-000000000012'
  );
  if v_visible <> 0 then
    raise exception 'Parts clerk unexpectedly has direct access to vehicle intake rows.';
  end if;
end
$parts_clerk_direct_access$;

-- Disabled warehouse and advisor accounts must be rejected even when
-- an old authenticated JWT is still presented to the RPC.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000005',true);
do $disabled_parts_clerk$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_purchased(
      '91000000-0000-0000-0000-000000000010','Dây curoa',false
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'A disabled parts clerk unexpectedly changed purchase status.';
  end if;
end
$disabled_parts_clerk$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000006',true);
do $disabled_advisor$
declare v_denied boolean := false;
begin
  begin
    perform public.update_vehicle_intake_advisor_details(
      '91000000-0000-0000-0000-000000000010',
      (select updated_at from public.vehicle_intakes where id='91000000-0000-0000-0000-000000000010'),
      false,null,''
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'A disabled advisor unexpectedly changed vehicle details.';
  end if;
end
$disabled_advisor$;

-- A disabled parts clerk must also lose read access to the queue with an old JWT.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000005',true);
do $disabled_parts_clerk_queue$
declare v_denied boolean := false;
begin
  begin
    perform * from public.get_parts_clerk_external_parts_requests();
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'A disabled parts clerk unexpectedly read the external-parts queue.';
  end if;
end
$disabled_parts_clerk_queue$;

-- An ordinary employee cannot read parts requests.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000003',true);
do $outsider_visibility$
declare v_denied boolean := false;
begin
  begin
    perform * from public.get_parts_clerk_external_parts_requests();
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'An employee without the parts-clerk role unexpectedly read external-parts requests.';
  end if;
end
$outsider_visibility$;


-- A technician may read assigned vehicle rows, but must not read the isolated
-- external-parts table or either role-specific parts RPC.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000007',true);
do $technician_parts_isolation$
declare
  v_visible integer;
  v_rpc_denied boolean := false;
begin
  select count(*) into v_visible
  from public.vehicle_intake_external_parts
  where vehicle_intake_id='91000000-0000-0000-0000-000000000010';
  if v_visible <> 0 then
    raise exception 'Technician unexpectedly read isolated external-parts data.';
  end if;

  begin
    perform * from public.get_vehicle_intake_external_parts();
  exception when others then
    v_rpc_denied := true;
  end;
  if not v_rpc_denied then
    raise exception 'Technician unexpectedly executed the authorized external-parts read RPC.';
  end if;

  v_rpc_denied := false;
  begin
    perform * from public.get_parts_clerk_external_parts_requests();
  exception when others then
    v_rpc_denied := true;
  end;
  if not v_rpc_denied then
    raise exception 'Technician unexpectedly executed the parts-clerk queue RPC.';
  end if;

  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime' and schemaname='public'
      and tablename='vehicle_intake_external_parts'
  ) then
    raise exception 'External-parts table must be included in the Realtime publication.';
  end if;

  if exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='vehicle_intakes'
      and column_name in ('external_parts','external_parts_purchased')
  ) then
    raise exception 'Sensitive external-parts columns remain on vehicle_intakes.';
  end if;
end
$technician_parts_isolation$;

-- KTV must not receive direct SELECT privileges on immutable purchase/order histories,
-- and must not execute the role-specific order-status RPC.
do $technician_history_isolation$
declare v_rpc_denied boolean := false;
begin
  if has_table_privilege(current_user,'public.vehicle_intake_external_part_events','SELECT')
     or has_table_privilege(current_user,'public.vehicle_intake_external_part_orders','SELECT')
     or has_table_privilege(current_user,'public.vehicle_intake_external_part_order_events','SELECT') then
    raise exception 'Technicians must not have direct SELECT privileges on parts purchase/order history tables.';
  end if;
  begin
    perform * from public.get_vehicle_intake_external_part_order_status();
  exception when others then
    v_rpc_denied := true;
  end;
  if not v_rpc_denied then
    raise exception 'Technician unexpectedly executed the external-part order-status RPC.';
  end if;
end
$technician_history_isolation$;

-- Parts clerks receive their own queue RPC, not the advisor/oversight order-status RPC.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);
do $parts_clerk_order_status_isolation$
declare v_rpc_denied boolean := false;
begin
  begin
    perform * from public.get_vehicle_intake_external_part_order_status();
  exception when others then
    v_rpc_denied := true;
  end;
  if not v_rpc_denied then
    raise exception 'Parts clerk unexpectedly executed the advisor/oversight order-status RPC.';
  end if;
end
$parts_clerk_order_status_isolation$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000003',true);

-- Neither an ordinary employee nor an advisor may mutate warehouse purchase status.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000003',true);
do $outsider_purchase_write$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_purchased(
      '91000000-0000-0000-0000-000000000010','Dây curoa',false
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'An ordinary employee unexpectedly changed warehouse purchase status.';
  end if;
end
$outsider_purchase_write$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
do $advisor_purchase_write$
declare v_denied boolean := false;
begin
  begin
    perform public.set_external_part_purchased(
      '91000000-0000-0000-0000-000000000010','Dây curoa',false
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'An advisor unexpectedly changed warehouse purchase status directly.';
  end if;
end
$advisor_purchase_write$;

reset role;
rollback;
