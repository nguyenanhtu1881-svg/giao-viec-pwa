-- Regression test: assignees of one task maintain independent progress.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
)
values
  ('20000000-0000-0000-0000-000000000001','authenticated','authenticated','task-admin@example.invalid','',now(),'{}','{"full_name":"Task Admin"}'),
  ('20000000-0000-0000-0000-000000000002','authenticated','authenticated','task-tech1@example.invalid','',now(),'{}','{"full_name":"Task Tech 1"}'),
  ('20000000-0000-0000-0000-000000000003','authenticated','authenticated','task-tech2@example.invalid','',now(),'{}','{"full_name":"Task Tech 2"}'),
  ('20000000-0000-0000-0000-000000000004','authenticated','authenticated','task-outsider@example.invalid','',now(),'{}','{"full_name":"Task Outsider"}');

insert into public.profiles (id,full_name,email,role,active,work_role)
values
  ('20000000-0000-0000-0000-000000000001','Task Admin','task-admin@example.invalid','admin',true,'manager'),
  ('20000000-0000-0000-0000-000000000002','Task Tech 1','task-tech1@example.invalid','employee',true,'technician'),
  ('20000000-0000-0000-0000-000000000003','Task Tech 2','task-tech2@example.invalid','employee',true,'technician'),
  ('20000000-0000-0000-0000-000000000004','Task Outsider','task-outsider@example.invalid','employee',true,'technician');

insert into public.tasks (id,title,due_at,assignee_id,created_by)
values ('20000000-0000-0000-0000-000000000010','Kiểm tra độc lập tiến độ',now()+interval '1 day',
        '20000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001');

insert into public.task_assignees(task_id,employee_id)
values
 ('20000000-0000-0000-0000-000000000010','20000000-0000-0000-0000-000000000002'),
 ('20000000-0000-0000-0000-000000000010','20000000-0000-0000-0000-000000000003');

set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
do $$
declare v_denied boolean := false;
begin
  begin
    perform public.update_task_status('20000000-0000-0000-0000-000000000010','doing',null);
  exception when others then v_denied := true;
  end;
  if not v_denied then raise exception 'An employee outside the assignment changed the task.'; end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',true);
select public.update_task_status('20000000-0000-0000-0000-000000000010','doing',null);
select public.update_task_status('20000000-0000-0000-0000-000000000010','done',null);

do $$
declare v_one text; v_summary text;
begin
  select status into v_one from public.task_assignees
   where task_id='20000000-0000-0000-0000-000000000010'
     and employee_id='20000000-0000-0000-0000-000000000002';
  select status into v_summary from public.tasks
   where id='20000000-0000-0000-0000-000000000010';
  if v_one <> 'done' or v_summary <> 'doing' then
    raise exception 'One assignee progress did not remain independent in the task summary.';
  end if;
end
$$;

-- Verify the other assignee was not changed, using the authorized Admin role.
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $$
declare v_other text;
begin
  select status into v_other from public.task_assignees
   where task_id='20000000-0000-0000-0000-000000000010'
     and employee_id='20000000-0000-0000-0000-000000000003';
  if v_other <> 'todo' then
    raise exception 'Updating one assignee changed another assignee progress.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
select public.update_task_status('20000000-0000-0000-0000-000000000010','doing',null);

do $$
declare v_summary text;
begin
  select status into v_summary from public.tasks
   where id='20000000-0000-0000-0000-000000000010';
  if v_summary <> 'doing' then
    raise exception 'Task summary did not reflect the remaining assignee progress.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.update_task_status('20000000-0000-0000-0000-000000000010','paused',null);
  exception when others then v_failed := true;
  end;
  if not v_failed then raise exception 'Pausing without a reason should fail.'; end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
select public.update_task_status('20000000-0000-0000-0000-000000000010','done',null);

do $$
declare v_one text; v_two text; v_summary text;
begin
  select status into v_one from public.task_assignees
   where task_id='20000000-0000-0000-0000-000000000010'
     and employee_id='20000000-0000-0000-0000-000000000002';
  select status into v_two from public.task_assignees
   where task_id='20000000-0000-0000-0000-000000000010'
     and employee_id='20000000-0000-0000-0000-000000000003';
  select status into v_summary from public.tasks
   where id='20000000-0000-0000-0000-000000000010';
  if v_one <> 'done' or v_two <> 'done' or v_summary <> 'done' then
    raise exception 'Admin override did not update every assignee and task summary.';
  end if;
end
$$;

reset role;
rollback;
