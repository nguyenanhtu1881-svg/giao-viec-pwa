-- A technician with any open assignment cannot be deactivated or moved
-- to another role, even when the profile update bypasses the frontend.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('94000000-0000-0000-0000-000000000001','authenticated','authenticated','profile-integrity-tech@example.invalid','',now(),'{}','{}'),
  ('94000000-0000-0000-0000-000000000002','authenticated','authenticated','profile-integrity-advisor@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,role,active,work_role) values
  ('94000000-0000-0000-0000-000000000001','Integrity Technician','profile-integrity-tech@example.invalid','employee',true,'technician'),
  ('94000000-0000-0000-0000-000000000002','Integrity Advisor','profile-integrity-advisor@example.invalid','employee',true,'intake')
on conflict (id) do update set
  full_name=excluded.full_name,email=excluded.email,role=excluded.role,
  active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('94000000-0000-0000-0000-000000000010','50H-94010',
   '94000000-0000-0000-0000-000000000002/integrity.jpg',4,
   '94000000-0000-0000-0000-000000000002',now());

insert into public.vehicle_intake_technicians
  (vehicle_intake_id,technician_id,assigned_by,status,pause_reason)
values
  ('94000000-0000-0000-0000-000000000010',
   '94000000-0000-0000-0000-000000000001',
   '94000000-0000-0000-0000-000000000002','paused','Tạm dừng kiểm thử');

do $test$
begin
  begin
    update public.profiles set active=false
    where id='94000000-0000-0000-0000-000000000001';
    raise exception 'Expected deactivation to be rejected while assignment is open.';
  exception when raise_exception then
    if sqlerrm not like '%Không thể khóa hoặc đổi vai trò%' then
      raise;
    end if;
  end;

  begin
    update public.profiles set work_role='intake'
    where id='94000000-0000-0000-0000-000000000001';
    raise exception 'Expected work-role change to be rejected while assignment is open.';
  exception when raise_exception then
    if sqlerrm not like '%Không thể khóa hoặc đổi vai trò%' then
      raise;
    end if;
  end;

  if not exists (
    select 1 from public.profiles
    where id='94000000-0000-0000-0000-000000000001'
      and active=true and work_role='technician'
  ) then
    raise exception 'Rejected profile changes must leave technician profile unchanged.';
  end if;
end
$test$;

rollback;
