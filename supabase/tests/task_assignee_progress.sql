-- Isolated local-Postgres regression tests for per-assignee task progress.
-- The transaction is rolled back; no Production data is touched.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
)
values
  ('20000000-0000-0000-0000-000000000001','authenticated','authenticated','task-admin@example.invalid','',now(),'{}','{"full_name":"Task Admin"}'),
  ('20000000-0000-0000-0000-000000000002','authenticated','authenticated','task-tech1@example.invalid','',now(),'{}','{"full_name":"Task Employee 1"}'),
  ('20000000-0000-0000-0000-000000000003','authenticated','authenticated','task-tech2@example.invalid','',now(),'{}','{"full_name":"Task Employee 2"}'),
  ('20000000-0000-0000-0000-000000000004','authenticated','authenticated','task-outsider@example.invalid','',now(),'{}','{"full_name":"Task Outsider"}');

insert into public.profiles (id, full_name, email, role, active, work_role)
values
  ('20000000-0000-0000-0000-000000000001','Task Admin','task-admin@example.invalid','admin',true,'manager'),
  ('20000000-0000-0000-0000-000000000002','Task Employee 1','task-tech1@example.invalid','employee',true,'technician'),
  ('20000000-0000-0000-0000-000000000003','Task Employee 2','task-tech2@example.invalid','employee',true,'technician'),
  ('20000000-0000-0000-0000-000000000004','Task Outsider','task-outsider@example.invalid','employee',true,'technician')
on conflict (id) do update
set full_name = excluded.full_name,
    email = excluded.email,
    role = excluded.role,
    active = excluded.active,
    work_role = excluded.work_role;

set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);

do $$
declare
  v_task_id uuid;
begin
  v_task_id := public.create_task_with_assignees(
    'Kiểm tra tiến độ nhiều nhân viên',
    'Bài kiểm tra giao việc độc lập.',
    now() + interval '1 day',
    'normal',
    array[
      '20000000-0000-0000-0000-000000000002'::uuid,
      '20000000-0000-0000-0000-000000000003'::uuid
    ]
  );
  perform set_config('test.task_id', v_task_id::text, true);
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
select public.update_task_status(current_setting('test.task_id')::uuid,'doing',null);

do $$
declare
  v_first text;
  v_second text;
  v_summary text;
begin
  select status into v_first from public.task_assignees
  where task_id = current_setting('test.task_id')::uuid
    and employee_id = auth.uid();
  select status into v_second from public.task_assignees
  where task_id = current_setting('test.task_id')::uuid
    and employee_id = '20000000-0000-0000-0000-000000000003';
  select status into v_summary from public.tasks
  where id = current_setting('test.task_id')::uuid;

  if v_first <> 'doing' or v_second <> 'todo' or v_summary <> 'doing' then
    raise exception 'Individual task progress leaked across assignees or summary status is incorrect.';
  end if;
end
$$;

do $$
declare
  v_failed boolean := false;
begin
  begin
    perform public.update_task_status(current_setting('test.task_id')::uuid,'paused',null);
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Expected pausing a task without a reason to fail.';
  end if;
end
$$;

select public.update_task_status(current_setting('test.task_id')::uuid,'paused','Chờ phụ tùng');

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
do $$
declare
  v_failed boolean := false;
begin
  begin
    perform public.update_task_status(current_setting('test.task_id')::uuid,'doing',null);
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An employee who is not assigned unexpectedly changed task progress.';
  end if;
end
$$;

-- Employees must not bypass the RPC and write another assignee's progress
-- or create assignments directly through the table API.
do $$
declare
  v_failed boolean := false;
begin
  begin
    update public.task_assignees
    set status = 'done', completed_at = now()
    where task_id = current_setting('test.task_id')::uuid
      and employee_id = '20000000-0000-0000-0000-000000000002';
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An employee unexpectedly changed task_assignees directly.';
  end if;
end
$$;

do $$
declare
  v_failed boolean := false;
begin
  begin
    insert into public.task_assignees (task_id, employee_id)
    values (
      current_setting('test.task_id')::uuid,
      '20000000-0000-0000-0000-000000000004'
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An employee unexpectedly created a task assignment directly.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
select public.update_task_status(current_setting('test.task_id')::uuid,'done',null);

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $$
declare
  v_summary text;
  v_done integer;
begin
  select status into v_summary from public.tasks
  where id = current_setting('test.task_id')::uuid;
  select count(*) filter (where status = 'done') into v_done
  from public.task_assignees where task_id = current_setting('test.task_id')::uuid;
  if v_summary <> 'doing' or v_done <> 1 then
    raise exception 'Task summary must remain incomplete until every assignee finishes.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
select public.update_task_status(current_setting('test.task_id')::uuid,'doing',null);
select public.update_task_status(current_setting('test.task_id')::uuid,'done',null);

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $$
declare
  v_summary text;
  v_done integer;
  v_history integer;
begin
  select status into v_summary from public.tasks
  where id = current_setting('test.task_id')::uuid;
  select count(*) filter (where status = 'done') into v_done
  from public.task_assignees where task_id = current_setting('test.task_id')::uuid;
  select count(*) into v_history from public.task_status_history
  where task_id = current_setting('test.task_id')::uuid;

  if v_summary <> 'done' or v_done <> 2 or v_history <> 5 then
    raise exception 'Final task completion or individual progress history is incorrect.';
  end if;
end
$$;

rollback;
