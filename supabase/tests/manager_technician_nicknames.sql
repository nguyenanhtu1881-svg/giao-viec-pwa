-- Regression tests for persistent, manager-scoped technician nicknames.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('20000000-0000-0000-0000-000000000001','authenticated','authenticated','nickname-manager-a@example.invalid','',now(),'{}','{}'),
  ('20000000-0000-0000-0000-000000000002','authenticated','authenticated','nickname-manager-b@example.invalid','',now(),'{}','{}'),
  ('20000000-0000-0000-0000-000000000003','authenticated','authenticated','nickname-tech@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,role,active,work_role)
values
  ('20000000-0000-0000-0000-000000000001','Manager A','nickname-manager-a@example.invalid','employee',true,'manager'),
  ('20000000-0000-0000-0000-000000000002','Manager B','nickname-manager-b@example.invalid','employee',true,'manager'),
  ('20000000-0000-0000-0000-000000000003','Nguyễn Văn KTV','nickname-tech@example.invalid','employee',true,'technician')
on conflict (id) do update set full_name=excluded.full_name,email=excluded.email,role=excluded.role,active=excluded.active,work_role=excluded.work_role;

set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);

insert into public.manager_technician_nicknames(manager_id,technician_id,nickname)
values ('20000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','KTV máy 1');

do $assert_manager_a$
declare v_count integer; v_nickname text; v_full_name text;
begin
  select count(*), max(nickname) into v_count,v_nickname
  from public.manager_technician_nicknames
  where manager_id=auth.uid() and technician_id='20000000-0000-0000-0000-000000000003';
  select full_name into v_full_name from public.profiles
  where id='20000000-0000-0000-0000-000000000003';
  if v_count<>1 or v_nickname<>'KTV máy 1' or v_full_name<>'Nguyễn Văn KTV' then
    raise exception 'Nickname persistence or canonical full name preservation failed.';
  end if;
end
$assert_manager_a$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
do $assert_manager_isolation$
declare v_count integer;
begin
  select count(*) into v_count from public.manager_technician_nicknames
  where manager_id='20000000-0000-0000-0000-000000000001';
  if v_count<>0 then raise exception 'Manager B can read Manager A nicknames.'; end if;
  update public.manager_technician_nicknames set nickname='Unauthorized'
  where manager_id='20000000-0000-0000-0000-000000000001';
  get diagnostics v_count = row_count;
  if v_count<>0 then raise exception 'Manager B changed Manager A nickname.'; end if;
end
$assert_manager_isolation$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $assert_persistent_value$
declare v_nickname text;
begin
  select nickname into v_nickname from public.manager_technician_nicknames
  where manager_id=auth.uid() and technician_id='20000000-0000-0000-0000-000000000003';
  if v_nickname<>'KTV máy 1' then
    raise exception 'Nickname did not persist across sessions.';
  end if;
end
$assert_persistent_value$;

reset role;
rollback;
