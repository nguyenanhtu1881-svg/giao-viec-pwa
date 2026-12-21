-- Warehouse staff can update independent stock/quotation statuses with audit,
-- while the owning advisor is read-only and unrelated advisors cannot see the record.
begin;

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data) values
 ('94000000-0000-0000-0000-000000000001','authenticated','authenticated','warehouse-status@example.invalid','',now(),'{}','{}'),
 ('94000000-0000-0000-0000-000000000002','authenticated','authenticated','advisor-status@example.invalid','',now(),'{}','{}'),
 ('94000000-0000-0000-0000-000000000003','authenticated','authenticated','other-advisor-status@example.invalid','',now(),'{}','{}');

insert into public.profiles(id,full_name,email,role,active,work_role) values
 ('94000000-0000-0000-0000-000000000001','Warehouse Status','warehouse-status@example.invalid','employee',true,'warehouse'),
 ('94000000-0000-0000-0000-000000000002','Owning Advisor','advisor-status@example.invalid','employee',true,'intake'),
 ('94000000-0000-0000-0000-000000000003','Other Advisor','other-advisor-status@example.invalid','employee',true,'intake')
on conflict(id) do update set role=excluded.role,active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes(id,plate_number,image_path,station_no,received_by,received_at)
values('94000000-0000-0000-0000-000000000010','50H-94010','94000000-0000-0000-0000-000000000002/status-test.jpg',1,'94000000-0000-0000-0000-000000000002',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','94000000-0000-0000-0000-000000000001',true);
select public.set_vehicle_intake_warehouse_status_checked(
 '94000000-0000-0000-0000-000000000010','partial','Thiếu lọc dầu và dây curoa','missing','pending',null,'unknown'
);

do $warehouse$
declare v_stock text; v_note text; v_quote text; v_events integer; v_updated integer; v_denied boolean := false;
begin
  select stock_status,missing_parts_note,quotation_status
    into v_stock,v_note,v_quote
  from public.vehicle_intake_warehouse_status
  where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  select count(*) into v_events from public.vehicle_intake_warehouse_status_events
  where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_stock is distinct from 'partial' or v_note is distinct from 'Thiếu lọc dầu và dây curoa' or v_quote is distinct from 'missing' or v_events<>2 then
    raise exception 'Warehouse status or audit mismatch: %, %, %, events %.',v_stock,v_note,v_quote,v_events;
  end if;
  begin
    update public.vehicle_intake_warehouse_status set quotation_status='available'
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
    get diagnostics v_updated = row_count;
  exception when insufficient_privilege then
    v_updated := 0;
  end;
  if v_updated<>0 then raise exception 'Warehouse status was directly updated outside the audited RPC.'; end if;
  begin
    perform public.set_vehicle_intake_warehouse_status_checked(
      '94000000-0000-0000-0000-000000000010','partial',null,null,'partial','Thiếu lọc dầu và dây curoa','missing'
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Partial stock status accepted without a missing-parts note.'; end if;
end
$warehouse$;

-- A stale edit must not overwrite a newer update; independent fields may still be updated.
do $conflict$
declare v_denied boolean := false; v_quote text;
begin
  begin
    perform public.set_vehicle_intake_warehouse_status_checked(
      '94000000-0000-0000-0000-000000000010',null,null,'available','pending',null,'unknown'
    );
  exception when others then
    if position('đã thay đổi' in sqlerrm)=0 then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'Stale warehouse quotation update was accepted.'; end if;
  select quotation_status into v_quote from public.vehicle_intake_warehouse_status
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_quote is distinct from 'missing' then raise exception 'Stale edit changed the quotation.'; end if;
  perform public.set_vehicle_intake_warehouse_status_checked(
    '94000000-0000-0000-0000-000000000010',null,null,'available','pending',null,'missing'
  );
end
$conflict$;

-- A stale stock edit must not overwrite the latest stock note or create audit events.
do $stock_conflict$
declare v_denied boolean := false; v_stock text; v_note text; v_quote text; v_before integer; v_after integer;
begin
  select count(*) into v_before from public.vehicle_intake_warehouse_status_events
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  begin
    perform public.set_vehicle_intake_warehouse_status_checked(
      '94000000-0000-0000-0000-000000000010','full',null,null,'pending',null,'available'
    );
  exception when others then
    if position('đã thay đổi' in sqlerrm)=0 then raise; end if;
    v_denied := true;
  end;
  if not v_denied then raise exception 'Stale stock edit was accepted.'; end if;
  select stock_status,missing_parts_note,quotation_status into v_stock,v_note,v_quote
    from public.vehicle_intake_warehouse_status
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  select count(*) into v_after from public.vehicle_intake_warehouse_status_events
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_stock is distinct from 'partial' or v_note is distinct from 'Thiếu lọc dầu và dây curoa' or v_quote is distinct from 'available' or v_before<>v_after then
    raise exception 'Rejected stock edit changed warehouse data or audit history.';
  end if;
end
$stock_conflict$;

-- An unrelated quotation change must not block a stock-only update.
do $independent_fields$
declare v_stock text; v_note text; v_quote text;
begin
  perform public.set_vehicle_intake_warehouse_status_checked(
    '94000000-0000-0000-0000-000000000010','full',null,null,'partial','Thiếu lọc dầu và dây curoa','missing'
  );
  select stock_status,missing_parts_note,quotation_status into v_stock,v_note,v_quote
    from public.vehicle_intake_warehouse_status
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_stock is distinct from 'full' or v_quote is distinct from 'available' then
    raise exception 'Stock-only update did not preserve the newer quotation: %, %.',v_stock,v_quote;
  end if;
  perform public.set_vehicle_intake_warehouse_status_checked(
    '94000000-0000-0000-0000-000000000010','partial','Thiếu lọc dầu và dây curoa',null,'full',v_note,'available'
  );
end
$independent_fields$;

-- A quotation-only update must preserve the latest stock status and note.
do $quote_only$
declare v_stock text; v_note text; v_quote text;
begin
  perform public.set_vehicle_intake_warehouse_status_checked(
    '94000000-0000-0000-0000-000000000010',null,null,'missing','partial','Thiếu lọc dầu và dây curoa','available'
  );
  select stock_status,missing_parts_note,quotation_status into v_stock,v_note,v_quote
    from public.vehicle_intake_warehouse_status
    where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_stock is distinct from 'partial' or v_note is distinct from 'Thiếu lọc dầu và dây curoa' or v_quote is distinct from 'missing' then
    raise exception 'Quotation-only update did not preserve stock: %, %, %.',v_stock,v_note,v_quote;
  end if;
end
$quote_only$;

select set_config('request.jwt.claim.sub','94000000-0000-0000-0000-000000000002',true);
do $advisor$
declare v_visible integer; v_denied boolean := false;
begin
  select count(*) into v_visible from public.vehicle_intake_warehouse_status
  where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_visible<>1 then raise exception 'Owning advisor must be able to read warehouse status.'; end if;
  begin
    perform public.set_vehicle_intake_warehouse_status_checked(
      '94000000-0000-0000-0000-000000000010',null,null,'available','partial','Thiếu lọc dầu và dây curoa','missing'
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then raise exception 'Advisor unexpectedly changed warehouse status.'; end if;
end
$advisor$;

select set_config('request.jwt.claim.sub','94000000-0000-0000-0000-000000000003',true);
do $other_advisor$
declare v_visible integer;
begin
  select count(*) into v_visible from public.vehicle_intake_warehouse_status
  where vehicle_intake_id='94000000-0000-0000-0000-000000000010';
  if v_visible<>0 then raise exception 'Unrelated advisor can see another advisor warehouse status.'; end if;
end
$other_advisor$;

rollback;
