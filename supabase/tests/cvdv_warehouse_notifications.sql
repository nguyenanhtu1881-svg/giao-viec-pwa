-- Quotation-missing notifications are persistent and visible only to their owning advisor.
begin;

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data) values
 ('95000000-0000-0000-0000-000000000001','authenticated','authenticated','warehouse-notify@example.invalid','',now(),'{}','{}'),
 ('95000000-0000-0000-0000-000000000002','authenticated','authenticated','advisor-notify@example.invalid','',now(),'{}','{}'),
 ('95000000-0000-0000-0000-000000000003','authenticated','authenticated','other-notify@example.invalid','',now(),'{}','{}');

insert into public.profiles(id,full_name,email,role,active,work_role) values
 ('95000000-0000-0000-0000-000000000001','Warehouse Notify','warehouse-notify@example.invalid','employee',true,'warehouse'),
 ('95000000-0000-0000-0000-000000000002','Owning Advisor Notify','advisor-notify@example.invalid','employee',true,'intake'),
 ('95000000-0000-0000-0000-000000000003','Other Advisor Notify','other-notify@example.invalid','employee',true,'intake')
on conflict(id) do update set role=excluded.role,active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes(id,plate_number,image_path,station_no,received_by,received_at)
values('95000000-0000-0000-0000-000000000010','50H-95010','95000000-0000-0000-0000-000000000002/notify-test.jpg',1,'95000000-0000-0000-0000-000000000002',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','95000000-0000-0000-0000-000000000001',true);
select public.set_vehicle_intake_warehouse_status_checked(
 '95000000-0000-0000-0000-000000000010',null,null,'missing','pending',null,'unknown'
);
-- Saving the same missing state again must not create a duplicate notification.
select public.set_vehicle_intake_warehouse_status_checked(
 '95000000-0000-0000-0000-000000000010',null,null,'missing','pending',null,'missing'
);

do $warehouse$
declare v_count integer;
begin
  select count(*) into v_count from public.profile_notifications
  where vehicle_intake_id='95000000-0000-0000-0000-000000000010';
  if v_count<>0 then
    raise exception 'Warehouse staff must not read advisor notifications.';
  end if;
end
$warehouse$;

select set_config('request.jwt.claim.sub','95000000-0000-0000-0000-000000000002',true);
do $owner$
declare v_count integer; v_plate text; v_updated integer; v_denied integer;
begin
  select count(*), max(vehicle_plate) into v_count,v_plate
  from public.profile_notifications
  where vehicle_intake_id='95000000-0000-0000-0000-000000000010'
    and read_at is null;
  if v_count<>1 or v_plate<>'50H-95010' then
    raise exception 'Owning advisor did not receive one persistent notification: %, %.',v_count,v_plate;
  end if;

  update public.profile_notifications set read_at=now()
  where vehicle_intake_id='95000000-0000-0000-0000-000000000010';
  get diagnostics v_updated = row_count;
  if v_updated<>1 then raise exception 'Owning advisor could not mark own notification as read.'; end if;

  begin
    update public.profile_notifications
      set recipient_id='95000000-0000-0000-0000-000000000003'
    where vehicle_intake_id='95000000-0000-0000-0000-000000000010';
    get diagnostics v_denied = row_count;
  exception when insufficient_privilege then
    v_denied := 0;
  end;
  if v_denied<>0 then raise exception 'Advisor was able to reassign notification ownership.'; end if;
end
$owner$;

-- Repeated "missing" saves do not spam; a later transition back to missing
-- after the advisor has corrected the quotation must create a fresh alert.
select set_config('request.jwt.claim.sub','95000000-0000-0000-0000-000000000001',true);
select public.set_vehicle_intake_warehouse_status_checked(
 '95000000-0000-0000-0000-000000000010',null,null,'available','pending',null,'missing'
);
select public.set_vehicle_intake_warehouse_status_checked(
 '95000000-0000-0000-0000-000000000010',null,null,'missing','pending',null,'available'
);

select set_config('request.jwt.claim.sub','95000000-0000-0000-0000-000000000002',true);
do $realert$
declare v_total integer; v_unread integer;
begin
  select count(*),count(*) filter(where read_at is null)
    into v_total,v_unread
  from public.profile_notifications
  where vehicle_intake_id='95000000-0000-0000-0000-000000000010';
  if v_total<>2 or v_unread<>1 then
    raise exception 'A new missing-quotation transition must create one fresh unread alert: total %, unread %.',v_total,v_unread;
  end if;
end
$realert$;

select set_config('request.jwt.claim.sub','95000000-0000-0000-0000-000000000003',true);
do $other$
declare v_count integer;
begin
  select count(*) into v_count from public.profile_notifications
  where vehicle_intake_id='95000000-0000-0000-0000-000000000010';
  if v_count<>0 then raise exception 'Unrelated advisor can read another advisor notification.'; end if;
end
$other$;

rollback;
