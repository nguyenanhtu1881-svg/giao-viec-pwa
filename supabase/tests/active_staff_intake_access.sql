-- A disabled account with a still-valid JWT must not read vehicle records,
-- technician assignments, audit events, or another advisor's intake rows.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('91000000-0000-0000-0000-000000000001','authenticated','authenticated','access-test-admin@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000002','authenticated','authenticated','access-test-disabled-tech@example.invalid','',now(),'{}','{}'),
  ('91000000-0000-0000-0000-000000000003','authenticated','authenticated','access-test-disabled-advisor@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,role,active,work_role) values
  ('91000000-0000-0000-0000-000000000001','Access Test Admin','access-test-admin@example.invalid','admin',true,'manager'),
  ('91000000-0000-0000-0000-000000000002','Disabled Technician','access-test-disabled-tech@example.invalid','employee',false,'technician'),
  ('91000000-0000-0000-0000-000000000003','Disabled Advisor','access-test-disabled-advisor@example.invalid','employee',false,'intake')
on conflict (id) do update set
  full_name=excluded.full_name,email=excluded.email,role=excluded.role,
  active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('91000000-0000-0000-0000-000000000010','50H-91010','access-test/vehicle.jpg',1,
   '91000000-0000-0000-0000-000000000003',now());

insert into public.vehicle_intake_technicians
  (vehicle_intake_id,technician_id,assigned_by)
values
  ('91000000-0000-0000-0000-000000000010',
   '91000000-0000-0000-0000-000000000002',
   '91000000-0000-0000-0000-000000000001');

insert into public.vehicle_intake_technician_events
  (vehicle_intake_id,technician_id,actor_id,actor_role,event_type,new_status)
values
  ('91000000-0000-0000-0000-000000000010',
   '91000000-0000-0000-0000-000000000002',
   '91000000-0000-0000-0000-000000000001',
   'admin','assigned','assigned');

set local role authenticated;
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);

do $disabled_technician$
declare v_intakes integer; v_assignments integer; v_events integer;
begin
  select count(*) into v_intakes from public.vehicle_intakes;
  select count(*) into v_assignments from public.vehicle_intake_technicians;
  select count(*) into v_events from public.vehicle_intake_technician_events;
  if v_intakes <> 0 or v_assignments <> 0 or v_events <> 0 then
    raise exception 'Disabled technician retained access: intakes %, assignments %, events %.',
      v_intakes,v_assignments,v_events;
  end if;
end
$disabled_technician$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000003',true);
do $disabled_advisor$
declare v_intakes integer; v_assignments integer;
begin
  select count(*) into v_intakes from public.vehicle_intakes;
  select count(*) into v_assignments from public.vehicle_intake_technicians;
  if v_intakes <> 0 or v_assignments <> 0 then
    raise exception 'Disabled advisor retained access: intakes %, assignments %.',
      v_intakes,v_assignments;
  end if;
end
$disabled_advisor$;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
do $active_admin$
declare v_intakes integer;
begin
  select count(*) into v_intakes from public.vehicle_intakes;
  if v_intakes <> 1 then
    raise exception 'Active admin should retain access to the test intake; found %.',v_intakes;
  end if;
end
$active_admin$;

rollback;
