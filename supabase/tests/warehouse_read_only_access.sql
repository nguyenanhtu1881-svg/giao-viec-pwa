-- Warehouse staff can read all workshop vehicle records and linked images,
-- but cannot update vehicle records or inherit Admin/manager dispatch privileges.
begin;
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data) values
 ('93000000-0000-0000-0000-000000000001','authenticated','authenticated','warehouse-access@example.invalid','',now(),'{}','{}'),
 ('93000000-0000-0000-0000-000000000002','authenticated','authenticated','warehouse-advisor@example.invalid','',now(),'{}','{}');
insert into public.profiles(id,full_name,email,role,active,work_role) values
 ('93000000-0000-0000-0000-000000000001','Warehouse User','warehouse-access@example.invalid','employee',true,'warehouse'),
 ('93000000-0000-0000-0000-000000000002','Advisor User','warehouse-advisor@example.invalid','employee',true,'intake')
on conflict(id) do update set active=excluded.active,work_role=excluded.work_role;
insert into public.vehicle_intakes(id,plate_number,image_path,station_no,received_by,received_at)
values('93000000-0000-0000-0000-000000000010','50H-93010','93000000-0000-0000-0000-000000000002/warehouse-test.jpg',1,'93000000-0000-0000-0000-000000000002',now());
insert into storage.objects(bucket_id,name)
values('vehicle-intakes','93000000-0000-0000-0000-000000000002/warehouse-test.jpg');

insert into public.vehicle_intake_technician_events(vehicle_intake_id,technician_id,actor_id,actor_role,event_type,new_status,reason)
values('93000000-0000-0000-0000-000000000010',null,'93000000-0000-0000-0000-000000000002','system','assigned','assigned','warehouse read policy test');

set local role authenticated;
select set_config('request.jwt.claim.sub','93000000-0000-0000-0000-000000000001',true);
do $warehouse$
declare v_intakes integer; v_images integer; v_events integer; v_updated integer;
begin
  if not public.is_active_warehouse_staff() then raise exception 'Active warehouse role helper should return true.'; end if;
  if public.is_admin() or public.is_active_workshop_manager() then raise exception 'Warehouse role must not inherit Admin or manager permissions.'; end if;
  select count(*) into v_intakes from public.vehicle_intakes where id='93000000-0000-0000-0000-000000000010';
  select count(*) into v_images from storage.objects where bucket_id='vehicle-intakes' and name='93000000-0000-0000-0000-000000000002/warehouse-test.jpg';
  select count(*) into v_events from public.vehicle_intake_technician_events where vehicle_intake_id='93000000-0000-0000-0000-000000000010';
  if v_intakes<>1 or v_images<>1 or v_events<>1 then raise exception 'Warehouse read access failed: vehicles %, images %, events %.',v_intakes,v_images,v_events; end if;
  begin
    update public.vehicle_intakes set plate_number='MUST-NOT-CHANGE'
    where id='93000000-0000-0000-0000-000000000010';
    get diagnostics v_updated = row_count;
  exception when insufficient_privilege then
    -- A missing UPDATE grant is also a valid denial; RLS may instead return zero rows.
    v_updated := 0;
  end;
  if v_updated <> 0 then
    raise exception 'Warehouse unexpectedly updated a vehicle record.';
  end if;
end
$warehouse$;
rollback;
