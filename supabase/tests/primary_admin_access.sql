-- The designated HDMN account alone can administer employee profiles.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('93000000-0000-0000-0000-000000000001','authenticated','authenticated','nguyenanhtu1881@accounts.hdmn.invalid','',now(),'{}','{}'),
  ('93000000-0000-0000-0000-000000000002','authenticated','authenticated','other-admin@example.invalid','',now(),'{}','{}'),
  ('93000000-0000-0000-0000-000000000003','authenticated','authenticated','staff-primary-test@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,username,role,active,work_role) values
  ('93000000-0000-0000-0000-000000000001','HDMN Primary Admin','nguyenanhtu1881@gmail.com','nguyenanhtu1881','admin',true,'unassigned'),
  ('93000000-0000-0000-0000-000000000002','Other Admin','other-admin@example.invalid','otheradmin','admin',true,'unassigned'),
  ('93000000-0000-0000-0000-000000000003','Pending Staff','staff-primary-test@example.invalid','staffprimarytest','employee',false,'unassigned')
on conflict (id) do update set
  full_name=excluded.full_name,email=excluded.email,username=excluded.username,role=excluded.role,
  active=excluded.active,work_role=excluded.work_role;

set local role authenticated;
select set_config('request.jwt.claim.sub','93000000-0000-0000-0000-000000000001',true);

do $primary_admin$
declare v_count integer;
begin
  if not public.is_primary_admin() then
    raise exception 'The designated HDMN account must be recognized as primary Admin.';
  end if;
  update public.profiles set active=true,work_role='technician'
  where id='93000000-0000-0000-0000-000000000003';
  get diagnostics v_count = row_count;
  if v_count <> 1 then
    raise exception 'Primary Admin could not activate and assign the pending employee.';
  end if;
  begin
    update public.profiles set role='employee'
    where id='93000000-0000-0000-0000-000000000001';
    raise exception 'Primary Admin must not be demoted.';
  exception when others then
    if sqlerrm = 'Primary Admin must not be demoted.' then raise; end if;
  end;
end
$primary_admin$;

select set_config('request.jwt.claim.sub','93000000-0000-0000-0000-000000000002',true);

do $other_admin$
declare v_count integer;
begin
  if public.is_primary_admin() then
    raise exception 'A different Admin account must not be recognized as primary Admin.';
  end if;
  update public.profiles set active=false
  where id='93000000-0000-0000-0000-000000000003';
  get diagnostics v_count = row_count;
  if v_count <> 0 then
    raise exception 'A non-primary Admin must not update employee profiles.';
  end if;
end
$other_admin$;

rollback;
