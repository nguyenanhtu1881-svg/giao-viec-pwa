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

-- Make one assignee paused while the other is done. The task summary is
-- "paused", while the lexicographically smallest individual status is "done".
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000003',true);
select public.update_task_status('20000000-0000-0000-0000-000000000010','paused','Chờ phụ tùng');

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
select public.update_task_status('20000000-0000-0000-0000-000000000010','done',null);

do $$
declare v_old_status text;
begin
  select old_status into v_old_status
  from public.task_status_history
  where task_id='20000000-0000-0000-0000-000000000010'
    and changed_by='20000000-0000-0000-0000-000000000001'
  order by changed_at desc, id desc
  limit 1;
  if v_old_status <> 'paused' then
    raise exception 'Admin history must record the prior task summary, not an arbitrary assignee status.';
  end if;
end
$$;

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


-- Atomic task creation: the RPC creates the task and all assignee rows together.
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $$
declare
  v_task_id uuid;
  v_assignee_count integer;
  v_failed boolean := false;
begin
  v_task_id := public.create_task_with_assignees(
    'Kiểm thử giao việc nguyên tử',
    'Tạo cùng lúc hai người thực hiện',
    now() + interval '1 day',
    'normal',
    array[
      '20000000-0000-0000-0000-000000000002'::uuid,
      '20000000-0000-0000-0000-000000000003'::uuid
    ]
  );
  select count(*) into v_assignee_count
  from public.task_assignees where task_id = v_task_id;
  if v_assignee_count <> 2 then
    raise exception 'Atomic task creation did not create every assignee.';
  end if;

  begin
    perform public.create_task_with_assignees(
      'Không được tạo việc mồ côi',
      null,
      now() + interval '1 day',
      'normal',
      array[
        '20000000-0000-0000-0000-000000000002'::uuid,
        '20000000-0000-0000-0000-000000000099'::uuid
      ]
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Task creation accepted a non-existent assignee.';
  end if;
  if exists (select 1 from public.tasks where title = 'Không được tạo việc mồ côi') then
    raise exception 'A failed task creation left an orphan task.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000004',true);
do $$
declare v_denied boolean := false;
begin
  begin
    perform public.create_task_with_assignees(
      'Nhân viên không được tự giao việc',
      null,
      now() + interval '1 day',
      'normal',
      array['20000000-0000-0000-0000-000000000002'::uuid]
    );
  exception when others then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'A non-admin created a task.';
  end if;
end
$$;
reset role;
rollback;
