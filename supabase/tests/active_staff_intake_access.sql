-- A disabled advisor with an old JWT cannot create intake rows, upload
-- intake images, or delete their previously uploaded intake images.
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

insert into public.intake_station_users(profile_id,station_no)
values ('91000000-0000-0000-0000-000000000003',4)
on conflict (profile_id) do update set station_no=excluded.station_no;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('91000000-0000-0000-0000-000000000010','50H-91010',
   '91000000-0000-0000-0000-000000000003/existing.jpg',4,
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

-- Seed a private Storage object as the database owner so DELETE can be tested.
insert into storage.objects(bucket_id,name)
values ('vehicle-intakes','91000000-0000-0000-0000-000000000003/existing.jpg');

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
declare v_intakes integer; v_assignments integer; v_storage integer;
begin
  select count(*) into v_intakes from public.vehicle_intakes;
  select count(*) into v_assignments from public.vehicle_intake_technicians;
  select count(*) into v_storage from storage.objects where bucket_id='vehicle-intakes';
  if v_intakes <> 0 or v_assignments <> 0 or v_storage <> 0 then
    raise exception 'Disabled advisor retained read access: intakes %, assignments %, storage %.',
      v_intakes,v_assignments,v_storage;
  end if;

  begin
    insert into public.vehicle_intakes
      (plate_number,image_path,station_no,received_by)
    values ('50H-NEW','91000000-0000-0000-0000-000000000003/new.jpg',4,
      '91000000-0000-0000-0000-000000000003');
    raise exception 'Disabled advisor unexpectedly inserted an intake.';
  exception when insufficient_privilege then
    null;
  end;

  begin
    insert into storage.objects(bucket_id,name)
    values ('vehicle-intakes','91000000-0000-0000-0000-000000000003/new.jpg');
    raise exception 'Disabled advisor unexpectedly uploaded an image.';
  exception when insufficient_privilege then
    null;
  end;

  -- Storage protects storage.objects from direct SQL DELETE before the
  -- Storage API can be exercised. Verify the effective DELETE policy itself
  -- retains the active-role predicate instead of issuing a raw table DELETE.
  if not exists (
    select 1
    from pg_policies
    where schemaname = 'storage'
      and tablename = 'objects'
      and policyname = 'intake users delete own intake images'
      and cmd = 'DELETE'
      and qual ilike '%active = true%'
      and qual ilike '%work_role = ''intake''%'
  ) then
    raise exception 'Storage DELETE policy must require an active intake advisor.';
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
