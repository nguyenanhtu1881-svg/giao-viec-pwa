-- Regression coverage for the public signup position request.
-- A requested position is stored for review but never grants activation or Admin.
-- The isolated database bootstrap does not install Supabase Auth's hosted
-- on_auth_user_created trigger. Add the same trigger only when absent so this
-- test exercises the real handle_new_user() function on local Postgres too.
do $$
begin
  if not exists (
    select 1
    from pg_trigger t
    join pg_proc p on p.oid = t.tgfoid
    where t.tgrelid = 'auth.users'::regclass
      and not t.tgisinternal
      and p.pronamespace = 'public'::regnamespace
      and p.proname = 'handle_new_user'
  ) then
    execute 'create trigger test_signup_requested_work_role after insert on auth.users for each row execute function public.handle_new_user()';
  end if;
end
$$;

begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
)
values
  ('20000000-0000-0000-0000-000000000001','authenticated','authenticated','signup-manager@example.invalid','',now(),'{}','{"full_name":"Requested Manager","username":"ql.xuong","requested_work_role":"manager"}'),
  ('20000000-0000-0000-0000-000000000002','authenticated','authenticated','signup-tech@example.invalid','',now(),'{}','{"full_name":"Requested Technician","username":"ktv.test01","requested_work_role":"technician"}'),
  ('20000000-0000-0000-0000-000000000003','authenticated','authenticated','signup-invalid@example.invalid','',now(),'{}','{"full_name":"Invalid Role","requested_work_role":"super_admin"}'),
  ('20000000-0000-0000-0000-000000000004','authenticated','authenticated','signup-no-role@example.invalid','',now(),'{}','{"full_name":"No Requested Role"}'),
  ('20000000-0000-0000-0000-000000000005','authenticated','authenticated','signup-warehouse@example.invalid','',now(),'{}','{"full_name":"Requested Warehouse","username":"kho.test01","requested_work_role":"warehouse"}'),
  ('20000000-0000-0000-0000-000000000006','authenticated','authenticated','signup-parts@example.invalid','',now(),'{}','{"full_name":"Requested Parts Clerk","username":"phutung.test","requested_work_role":"parts_clerk"}');

do $$
declare
  v_manager public.profiles%rowtype;
  v_technician public.profiles%rowtype;
  v_invalid public.profiles%rowtype;
  v_missing public.profiles%rowtype;
  v_warehouse public.profiles%rowtype;
  v_parts public.profiles%rowtype;
begin
  select * into v_manager from public.profiles where id='20000000-0000-0000-0000-000000000001';
  select * into v_technician from public.profiles where id='20000000-0000-0000-0000-000000000002';
  select * into v_invalid from public.profiles where id='20000000-0000-0000-0000-000000000003';
  select * into v_missing from public.profiles where id='20000000-0000-0000-0000-000000000004';
  select * into v_warehouse from public.profiles where id='20000000-0000-0000-0000-000000000005';
  select * into v_parts from public.profiles where id='20000000-0000-0000-0000-000000000006';

  if v_manager.id is null or v_manager.work_role <> 'manager'
     or v_manager.role <> 'employee' or v_manager.active is distinct from false or v_manager.username <> 'ql.xuong' then
    raise exception 'Requested manager signup must be pending and must not grant Admin.';
  end if;
  if v_technician.id is null or v_technician.work_role <> 'technician'
     or v_technician.role <> 'employee' or v_technician.active is distinct from false or v_technician.username <> 'ktv.test01' then
    raise exception 'Requested technician position was not stored as a pending employee.';
  end if;
  if v_invalid.id is null or v_invalid.work_role <> 'unassigned'
     or v_invalid.role <> 'employee' or v_invalid.active is distinct from false then
    raise exception 'Unsupported requested position must fall back to unassigned pending employee.';
  end if;
  if v_missing.id is null or v_missing.username <> 'signup-no-role' or v_missing.work_role <> 'unassigned'
     or v_missing.role <> 'employee' or v_missing.active is distinct from false then
    raise exception 'Missing requested position must fall back to unassigned pending employee.';
  end if;
  if v_warehouse.id is null or v_warehouse.work_role <> 'warehouse'
     or v_warehouse.role <> 'employee' or v_warehouse.active is distinct from false
     or v_warehouse.username <> 'kho.test01' then
    raise exception 'Requested warehouse position must remain pending and retain its username.';
  end if;
  if v_parts.id is null or v_parts.work_role <> 'parts_clerk'
     or v_parts.role <> 'employee' or v_parts.active is distinct from false
     or v_parts.username <> 'phutung.test' then
    raise exception 'Requested parts-clerk position must remain pending and retain its username.';
  end if;
end
$$;


-- Invalid and duplicate usernames must not create partially registered Auth users.
do $$
begin
  begin
    insert into auth.users (
      id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data
    ) values (
      '20000000-0000-0000-0000-000000000007','authenticated','authenticated',
      'signup-invalid-username@example.invalid','',now(),'{}',
      '{"full_name":"Invalid Username","username":"Bad Name","requested_work_role":"technician"}'
    );
    raise exception 'Expected invalid username to be rejected.';
  exception when others then
    if sqlerrm = 'Expected invalid username to be rejected.' then raise; end if;
    if sqlerrm not like '%Tên tài khoản không hợp lệ%' then raise; end if;
  end;

  begin
    insert into auth.users (
      id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data
    ) values (
      '20000000-0000-0000-0000-000000000008','authenticated','authenticated',
      'signup-duplicate-username@example.invalid','',now(),'{}',
      '{"full_name":"Duplicate Username","username":"QL.XUONG","requested_work_role":"technician"}'
    );
    raise exception 'Expected case-insensitive duplicate username to be rejected.';
  exception when unique_violation then
    null;
  end;
end
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);

do $$
begin
  if public.is_admin() then
    raise exception 'A public signup requesting manager position must not become an Admin.';
  end if;
end
$$;

rollback;
