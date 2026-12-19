-- Managers may operate the workshop dispatch view but must not gain Admin
-- privileges or broad access to employee profiles.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('92000000-0000-0000-0000-000000000001','authenticated','authenticated','manager-access@example.invalid','',now(),'{}','{}'),
  ('92000000-0000-0000-0000-000000000002','authenticated','authenticated','manager-tech@example.invalid','',now(),'{}','{}'),
  ('92000000-0000-0000-0000-000000000003','authenticated','authenticated','manager-disabled-tech@example.invalid','',now(),'{}','{}'),
  ('92000000-0000-0000-0000-000000000004','authenticated','authenticated','manager-advisor@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,role,active,work_role) values
  ('92000000-0000-0000-0000-000000000001','Access Test Manager','manager-access@example.invalid','employee',true,'manager'),
  ('92000000-0000-0000-0000-000000000002','Active Technician','manager-tech@example.invalid','employee',true,'technician'),
  ('92000000-0000-0000-0000-000000000003','Disabled Technician','manager-disabled-tech@example.invalid','employee',false,'technician'),
  ('92000000-0000-0000-0000-000000000004','Intake Advisor','manager-advisor@example.invalid','employee',true,'intake')
on conflict (id) do update set
  full_name=excluded.full_name,email=excluded.email,role=excluded.role,
  active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('92000000-0000-0000-0000-000000000010','50H-92010',
   '92000000-0000-0000-0000-000000000004/manager-test.jpg',4,
   '92000000-0000-0000-0000-000000000004',now());

insert into public.vehicle_intake_technicians
  (vehicle_intake_id,technician_id,assigned_by)
values
  ('92000000-0000-0000-0000-000000000010',
   '92000000-0000-0000-0000-000000000002',
   '92000000-0000-0000-0000-000000000001');

insert into public.vehicle_intake_technician_events
  (vehicle_intake_id,technician_id,actor_id,actor_role,event_type,new_status)
values
  ('92000000-0000-0000-0000-000000000010',
   '92000000-0000-0000-0000-000000000002',
   '92000000-0000-0000-0000-000000000001',
   'manager','assigned','assigned');

set local role authenticated;
select set_config('request.jwt.claim.sub','92000000-0000-0000-0000-000000000001',true);

do $manager$
declare
  v_intakes integer;
  v_assignments integer;
  v_events integer;
  v_active_technicians integer;
  v_other_profiles integer;
begin
  if public.is_admin() then
    raise exception 'Workshop manager must not be treated as Admin.';
  end if;
  if not public.is_active_workshop_manager() then
    raise exception 'Approved active manager must pass the manager helper.';
  end if;

  select count(*) into v_intakes from public.vehicle_intakes
  where id='92000000-0000-0000-0000-000000000010';
  select count(*) into v_assignments from public.vehicle_intake_technicians
  where vehicle_intake_id='92000000-0000-0000-0000-000000000010';
  select count(*) into v_events from public.vehicle_intake_technician_events
  where vehicle_intake_id='92000000-0000-0000-0000-000000000010';
  if v_intakes <> 1 or v_assignments <> 1 or v_events <> 1 then
    raise exception 'Manager dispatch view access failed: intakes %, assignments %, events %.',
      v_intakes,v_assignments,v_events;
  end if;

  select count(*) into v_active_technicians from public.profiles
  where id='92000000-0000-0000-0000-000000000002';
  select count(*) into v_other_profiles from public.profiles
  where id in (
    '92000000-0000-0000-0000-000000000003',
    '92000000-0000-0000-0000-000000000004'
  );
  if v_active_technicians <> 1 then
    raise exception 'Manager must see an active technician profile.';
  end if;
  if v_other_profiles <> 0 then
    raise exception 'Manager must not see inactive technicians or unrelated employee profiles.';
  end if;
end
$manager$;

reset role;
update public.profiles set active=false
where id='92000000-0000-0000-0000-000000000001';
set local role authenticated;

do $disabled_manager$
declare v_intakes integer;
begin
  if public.is_active_workshop_manager() then
    raise exception 'Deactivated manager must fail the manager helper.';
  end if;
  select count(*) into v_intakes from public.vehicle_intakes
  where id='92000000-0000-0000-0000-000000000010';
  if v_intakes <> 0 then
    raise exception 'Deactivated manager retained access to vehicle intakes.';
  end if;
end
$disabled_manager$;

rollback;
