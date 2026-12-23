-- Isolated local-Postgres regression tests; the transaction is rolled back.
-- Covers the additive UTC-stamped Phase 1 migration and Admin-wide audit visibility.
begin;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
)
values
  ('00000000-0000-0000-0000-000000000001','authenticated','authenticated','phase1-admin@example.invalid','',now(),'{}','{"full_name":"Phase 1 Admin"}'),
  ('00000000-0000-0000-0000-000000000002','authenticated','authenticated','phase1-tech1@example.invalid','',now(),'{}','{"full_name":"Phase 1 Tech 1"}'),
  ('00000000-0000-0000-0000-000000000003','authenticated','authenticated','phase1-tech2@example.invalid','',now(),'{}','{"full_name":"Phase 1 Tech 2"}'),
  ('00000000-0000-0000-0000-000000000004','authenticated','authenticated','phase1-outsider@example.invalid','',now(),'{}','{"full_name":"Phase 1 Outsider"}'),
  ('00000000-0000-0000-0000-000000000005','authenticated','authenticated','phase1-advisor@example.invalid','',now(),'{}','{"full_name":"Phase 1 Intake Advisor"}'),
  ('00000000-0000-0000-0000-000000000006','authenticated','authenticated','phase1-manager@example.invalid','',now(),'{}','{"full_name":"Phase 1 Workshop Manager","requested_work_role":"manager"}');

insert into public.profiles (id, full_name, email, role, active, work_role)
values
  ('00000000-0000-0000-0000-000000000001','Phase 1 Admin','phase1-admin@example.invalid','admin',true,'manager'),
  ('00000000-0000-0000-0000-000000000002','Phase 1 Tech 1','phase1-tech1@example.invalid','employee',true,'technician'),
  ('00000000-0000-0000-0000-000000000003','Phase 1 Tech 2','phase1-tech2@example.invalid','employee',true,'technician'),
  ('00000000-0000-0000-0000-000000000004','Phase 1 Outsider','phase1-outsider@example.invalid','employee',true,'technician'),
  ('00000000-0000-0000-0000-000000000005','Phase 1 Intake Advisor','phase1-advisor@example.invalid','employee',true,'intake'),
  ('00000000-0000-0000-0000-000000000006','Phase 1 Workshop Manager','phase1-manager@example.invalid','employee',true,'manager')
on conflict (id) do update
set full_name = excluded.full_name,
    email = excluded.email,
    role = excluded.role,
    active = excluded.active,
    work_role = excluded.work_role;

insert into public.vehicle_intakes (
  id, plate_number, image_path, station_no, received_by, received_at
)
values
  ('10000000-0000-0000-0000-000000000001','50H-00001','phase1/test-1.jpg',1,'00000000-0000-0000-0000-000000000001',now()),
  ('10000000-0000-0000-0000-000000000002','50H-00002','phase1/test-2.jpg',1,'00000000-0000-0000-0000-000000000001',now()),
  ('10000000-0000-0000-0000-000000000003','50H-00003','phase1/test-3.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '96 days'),
  ('10000000-0000-0000-0000-000000000004','50H-00004','phase1/test-4.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '89 days'),
  ('10000000-0000-0000-0000-000000000005','50H-00005','phase1/test-5.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '96 days'),
  ('10000000-0000-0000-0000-000000000006','50H-00006','phase1/test-6.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '96 days'),
  ('10000000-0000-0000-0000-000000000007','50H-00007','phase1/test-7.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '96 days'),
  ('10000000-0000-0000-0000-000000000008','50H-00008','phase1/test-8.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '96 days'),
  ('10000000-0000-0000-0000-000000000009','50H-00009','phase1/test-9.jpg',1,'00000000-0000-0000-0000-000000000005',now());

-- First plate confirmation must work for a previously blank intake and retain an audit row.
update public.vehicle_intakes set plate_number=null
where id='10000000-0000-0000-0000-000000000009';

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',true);
do $$
declare v_version timestamptz;
begin
  select updated_at into v_version from public.vehicle_intakes
  where id='10000000-0000-0000-0000-000000000009';
  perform public.confirm_vehicle_intake_plate('10000000-0000-0000-0000-000000000009',v_version,'51H-12345');
  if not exists (
    select 1 from public.vehicle_intake_plate_changes
    where vehicle_intake_id='10000000-0000-0000-0000-000000000009'
      and old_plate_number is null and new_plate_number='51H-12345'
      and changed_by='00000000-0000-0000-0000-000000000005'
  ) then raise exception 'First plate confirmation audit missing'; end if;
  if not exists (select 1 from public.vehicle_intakes
    where id='10000000-0000-0000-0000-000000000009' and plate_number='51H-12345'
  ) then raise exception 'First plate confirmation not saved'; end if;
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000001',
  array[
    '00000000-0000-0000-0000-000000000002'::uuid,
    '00000000-0000-0000-0000-000000000003'::uuid
  ]
);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000002',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000003',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000004',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000005',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000006',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000007',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000009',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

-- An intake advisor can read assignment progress for their own vehicle
-- without causing recursive RLS evaluation between the two tables.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000005',true);

do $$
declare
  v_assignments integer;
  v_own_vehicles integer;
  v_visible_technicians integer;
  v_unrelated_technicians integer;
begin
  select count(*) into v_assignments
  from public.vehicle_intake_technicians
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000009';

  select count(*) into v_own_vehicles
  from public.vehicle_intakes
  where received_by = auth.uid();

  select count(*) into v_visible_technicians
  from public.profiles
  where id = '00000000-0000-0000-0000-000000000002'
    and full_name = 'Phase 1 Tech 1';

  select count(*) into v_unrelated_technicians
  from public.profiles
  where id = '00000000-0000-0000-0000-000000000003';

  if v_assignments <> 1 or v_own_vehicles <> 1
     or v_visible_technicians <> 1 or v_unrelated_technicians <> 0 then
    raise exception 'Intake advisor cannot see own vehicle assignment progress and assigned technician identity.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000001','in_progress',null);

do $$
declare
  v_failed boolean := false;
begin
  begin
    perform public.update_vehicle_intake_technician_status(
      '10000000-0000-0000-0000-000000000001','paused',null
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Expected pausing without a reason to fail.';
  end if;
end
$$;

select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','paused','Thiếu phụ tùng'
);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','in_progress',null
);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','completed',null
);

do $$
declare
  v_status text;
  v_tech1_status text;
  v_tech2_status text;
begin
  select status into v_status
  from public.vehicle_intakes
  where id = '10000000-0000-0000-0000-000000000001';
  select status into v_tech1_status
  from public.vehicle_intake_technicians
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000001'
    and technician_id = '00000000-0000-0000-0000-000000000002';
  select status into v_tech2_status
  from public.vehicle_intake_technicians
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000001'
    and technician_id = '00000000-0000-0000-0000-000000000003';

  if v_status <> 'assigned' or v_tech1_status <> 'completed' or v_tech2_status <> 'assigned' then
    raise exception 'Multi-technician completion gate failed.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);

do $$
declare
  v_failed boolean := false;
begin
  begin
    perform public.update_vehicle_intake_technician_status(
      '10000000-0000-0000-0000-000000000001','in_progress',null
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An unassigned technician unexpectedly changed progress.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','in_progress',null
);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','completed',null
);

-- Admin can audit the complete event history across both assigned technicians.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

do $$
declare
  v_status text;
  v_event_count integer;
begin
  select status into v_status
  from public.vehicle_intakes
  where id = '10000000-0000-0000-0000-000000000001';
  select count(*) into v_event_count
  from public.vehicle_intake_technician_events
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000001';

  if v_status <> 'closed' then
    raise exception 'Vehicle did not close after the final technician completed.';
  end if;
  if v_event_count < 6 then
    raise exception 'Technician event history is incomplete.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.admin_close_vehicle_intake(
  '10000000-0000-0000-0000-000000000002',
  'Khách yêu cầu kết thúc hồ sơ trước khi hoàn tất toàn bộ công việc.'
);

select public.admin_close_vehicle_intake(
  '10000000-0000-0000-0000-000000000008',
  'Hồ sơ đóng ngoại lệ nhưng không có kỹ thuật viên được phân công.'
);

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000002','completed',null
);

do $$
declare
  v_status text;
  v_reason text;
  v_completed text;
begin
  select status, admin_close_reason into v_status, v_reason
  from public.vehicle_intakes
  where id = '10000000-0000-0000-0000-000000000002';
  select status into v_completed
  from public.vehicle_intake_technicians
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000002'
    and technician_id = '00000000-0000-0000-0000-000000000002';

  if v_status <> 'closed' or v_completed <> 'completed' or v_reason is null then
    raise exception 'Admin exception closure or subsequent technician completion failed.';
  end if;
end
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000003',
  array[
    '00000000-0000-0000-0000-000000000002'::uuid,
    '00000000-0000-0000-0000-000000000003'::uuid
  ]
);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000004',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000005',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000003','in_progress',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000003','completed',null);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.admin_close_vehicle_intake(
  '10000000-0000-0000-0000-000000000003',
  'Kiểm thử: hồ sơ đóng khi vẫn còn một kỹ thuật viên chưa hoàn thành.'
);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000004','in_progress',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000004','completed',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000005','in_progress',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000005','completed',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000006','in_progress',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000006','completed',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000007','in_progress',null);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000007','completed',null);

do $$
begin
  if has_table_privilege('authenticated','public.vehicle_intake_technicians','UPDATE') then
    raise exception 'Authenticated users still have direct UPDATE permission on technician assignments.';
  end if;
  if has_table_privilege('authenticated','public.vehicle_intakes','UPDATE') then
    raise exception 'Authenticated users still have direct UPDATE permission on vehicle intakes.';
  end if;
  if has_function_privilege('anon','public.update_vehicle_intake_technician_status(uuid,text,text)','EXECUTE') then
    raise exception 'Anonymous users can execute technician progress RPC.';
  end if;
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'tasks'
     ) then
    raise exception 'Task status changes are not enabled for Supabase Realtime.';
  end if;
end
$$;

-- Group tasks keep one progress row per assignee and derive the shared task
-- status only after every assigned employee has completed.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

do $$
declare
  v_task_id uuid;
  v_task_status text;
  v_tech1_status text;
  v_tech2_status text;
  v_history_count integer;
  v_history_tech1 integer;
  v_history_tech2 integer;
  v_visible_assignments integer;
  v_failed boolean;
begin
  v_task_id := public.create_task_with_assignees(
    'Phase 1 multi-assignee task',
    'Regression coverage for per-employee progress.',
    now() + interval '1 day',
    'normal',
    array[
      '00000000-0000-0000-0000-000000000002'::uuid,
      '00000000-0000-0000-0000-000000000003'::uuid
    ]
  );

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  perform public.update_task_status(v_task_id,'doing',null);

  v_failed := false;
  begin
    perform public.update_task_status(v_task_id,'paused',null);
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Expected pausing a group task without a reason to fail.';
  end if;

  perform public.update_task_status(v_task_id,'paused','Chờ phụ tùng');
  perform public.update_task_status(v_task_id,'doing',null);
  perform public.update_task_status(v_task_id,'done',null);

  select status into v_task_status from public.tasks where id = v_task_id;
  select status into v_tech1_status from public.task_assignees
  where task_id = v_task_id and employee_id = '00000000-0000-0000-0000-000000000002';
  select status into v_tech2_status from public.task_assignees
  where task_id = v_task_id and employee_id = '00000000-0000-0000-0000-000000000003';
  if v_task_status <> 'doing' or v_tech1_status <> 'done' or v_tech2_status <> 'todo' then
    raise exception 'Group task completed before all employees finished their own work.';
  end if;

  select count(*) into v_visible_assignments from public.task_assignees where task_id = v_task_id;
  if v_visible_assignments <> 1 then
    raise exception 'An employee can view another employee''s private assignment row.';
  end if;

  v_failed := false;
  begin
    update public.task_assignees set status = 'done'
    where task_id = v_task_id and employee_id = '00000000-0000-0000-0000-000000000003';
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An employee changed another assignee''s progress directly.';
  end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
  v_failed := false;
  begin
    perform public.update_task_status(v_task_id,'doing',null);
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An unassigned employee changed task progress.';
  end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
  perform public.update_task_status(v_task_id,'doing',null);
  perform public.update_task_status(v_task_id,'done',null);

  select status into v_task_status from public.tasks where id = v_task_id;
  select count(*) into v_history_count from public.task_status_history where task_id = v_task_id;
  select count(*) into v_history_tech1 from public.task_status_history
  where task_id = v_task_id and changed_by = '00000000-0000-0000-0000-000000000002';
  select count(*) into v_history_tech2 from public.task_status_history
  where task_id = v_task_id and changed_by = '00000000-0000-0000-0000-000000000003';
  if v_task_status <> 'done' then
    raise exception 'Group task did not complete after all assigned employees completed.';
  end if;
  if v_history_count <> 6 or v_history_tech1 <> 4 or v_history_tech2 <> 2 then
    raise exception 'Group task history was not attributed to each employee correctly.';
  end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
  select count(*) into v_visible_assignments
  from public.task_assignees where task_id = v_task_id;
  if v_visible_assignments <> 2 then
    raise exception 'Admin cannot see every assignee progress row.';
  end if;

  if has_table_privilege('authenticated','public.task_assignees','UPDATE') then
    raise exception 'Authenticated users still have direct UPDATE permission on task assignments.';
  end if;
  if has_function_privilege('anon','public.create_task_with_assignees(text,text,timestamptz,text,uuid[])','EXECUTE') then
    raise exception 'Anonymous users can execute the task creation RPC.';
  end if;
  if has_function_privilege('anon','public.is_admin()','EXECUTE')
     or has_function_privilege('anon','public.is_intake_owner_of_vehicle(uuid)','EXECUTE')
     or has_function_privilege('anon','public.is_technician_on_intake_owned_vehicle(uuid)','EXECUTE') then
    raise exception 'Anonymous users can execute a SECURITY DEFINER RLS helper.';
  end if;
  if not has_function_privilege('authenticated','public.is_intake_owner_of_vehicle(uuid)','EXECUTE')
     or not has_function_privilege('authenticated','public.is_technician_on_intake_owned_vehicle(uuid)','EXECUTE') then
    raise exception 'Authenticated RLS policies lost access to intake visibility helpers.';
  end if;
  if not has_function_privilege('authenticated','public.is_admin()','EXECUTE') then
    raise exception 'Authenticated RLS policies lost access to the admin helper.';
  end if;
  if not exists (
    select 1 from pg_proc p
    where p.oid = 'public.is_admin()'::regprocedure
      and p.prosecdef
      and p.proconfig @> array['search_path=""']
  ) then
    raise exception 'The admin helper is not SECURITY DEFINER with an empty search_path.';
  end if;
end
$$;


-- A task created by an older client may have tasks.assignee_id but no
-- task_assignees row. Admin recovery must preserve its shared progress state.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $legacy_task_recovery$
declare
  v_legacy_task_id uuid;
  v_status text;
begin
  insert into public.tasks (
    title, notes, status, pause_reason, due_at, priority, assignee_id, created_by
  ) values (
    'Phase 1 legacy task recovery',
    'Regression coverage for tasks without an assignment row.',
    'paused',
    'Chờ phụ tùng',
    now() + interval '1 day',
    'normal',
    '00000000-0000-0000-0000-000000000002',
    auth.uid()
  ) returning id into v_legacy_task_id;

  if exists (
    select 1 from public.task_assignees where task_id = v_legacy_task_id
  ) then
    raise exception 'Legacy task fixture unexpectedly received an assignment row.';
  end if;

  insert into public.task_assignees (
    task_id, employee_id, status, pause_reason, started_at
  ) values (
    v_legacy_task_id,
    '00000000-0000-0000-0000-000000000002',
    'paused',
    'Chờ phụ tùng',
    now()
  );

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  perform public.update_task_status(v_legacy_task_id,'done',null);

  select status into v_status
  from public.tasks where id = v_legacy_task_id;
  if v_status <> 'done' then
    raise exception 'Recovered legacy task did not continue through individual progress.';
  end if;
end
$legacy_task_recovery$;


-- Task creation is restricted to an active Admin and rejects duplicate or
-- inactive recipients before inserting any task rows.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $task_creation_employee_guard$
declare
  v_failed boolean := false;
begin
  begin
    perform public.create_task_with_assignees(
      'Unauthorized task creation',
      null,
      now() + interval '1 day',
      'normal',
      array['00000000-0000-0000-0000-000000000003'::uuid]
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'An ordinary employee created a task through the Admin RPC.';
  end if;
end
$task_creation_employee_guard$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $task_creation_recipient_validation$
declare
  v_failed boolean := false;
begin
  begin
    perform public.create_task_with_assignees(
      'Duplicate recipient task',
      null,
      now() + interval '1 day',
      'normal',
      array[
        '00000000-0000-0000-0000-000000000002'::uuid,
        '00000000-0000-0000-0000-000000000002'::uuid
      ]
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Task creation accepted duplicate employee IDs.';
  end if;

end
$task_creation_recipient_validation$;

-- Change fixture state with the test runner's owner role; authenticated users
-- must not be able to edit profile activation directly.
reset role;
update public.profiles set active = false
where id = '00000000-0000-0000-0000-000000000004';
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

do $inactive_task_recipient$
declare
  v_failed boolean := false;
begin
  begin
    perform public.create_task_with_assignees(
      'Inactive recipient task',
      null,
      now() + interval '1 day',
      'normal',
      array['00000000-0000-0000-0000-000000000004'::uuid]
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Task creation accepted an inactive employee.';
  end if;
end
$inactive_task_recipient$;


reset role;
set local role service_role;

-- Age by closure time, not intake time. A 96-day closed vehicle is
-- eligible only after all technicians complete; an 89-day vehicle is retained.
update public.vehicle_intakes
set closed_at = case
  when id = '10000000-0000-0000-0000-000000000004' then now() - interval '89 days'
  else now() - interval '96 days'
end
where id in (
  '10000000-0000-0000-0000-000000000003',
  '10000000-0000-0000-0000-000000000004',
  '10000000-0000-0000-0000-000000000005',
  '10000000-0000-0000-0000-000000000006',
  '10000000-0000-0000-0000-000000000007'
);

do $$
declare
  v_token5 uuid;
  v_token6 uuid;
  v_token7 uuid;
  v_retry_token uuid;
  v_retry_storage_removed_at timestamptz;
  v_claim record;
begin
  for v_claim in
    select * from public.claim_expired_vehicle_intakes(now() - interval '90 days', 100)
  loop
    if v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000003' then
      raise exception 'Cleanup claimed a vehicle with an unfinished technician.';
    end if;
    if v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000004' then
      raise exception 'Cleanup claimed a vehicle younger than 90 days.';
    end if;
    if v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000008' then
      raise exception 'Cleanup claimed a closed vehicle without any technician assignment.';
    end if;
    if v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000005' then
      v_token5 := v_claim.claim_token;
    elsif v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000006' then
      v_token6 := v_claim.claim_token;
    elsif v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000007' then
      v_token7 := v_claim.claim_token;
    end if;
  end loop;

  if v_token5 is null or v_token6 is null or v_token7 is null then
    raise exception 'Cleanup did not claim all eligible, completed vehicles older than 90 days.';
  end if;

  -- Normal path: Storage removal was confirmed, then the Database row is deleted.
  perform public.mark_vehicle_intake_storage_removed(
    '10000000-0000-0000-0000-000000000005', v_token5
  );
  perform public.finalize_vehicle_intake_cleanup(
    '10000000-0000-0000-0000-000000000005', v_token5
  );

  -- Simulate a Database finalization failure after Storage succeeded.
  perform public.mark_vehicle_intake_storage_removed(
    '10000000-0000-0000-0000-000000000006', v_token6
  );
  perform public.release_vehicle_intake_cleanup_claim(
    '10000000-0000-0000-0000-000000000006', v_token6,
    'Simulated Database failure after Storage removal.'
  );

  if not exists (
    select 1 from public.vehicle_intakes
    where id = '10000000-0000-0000-0000-000000000006'
      and cleanup_claimed_at is null
      and cleanup_claim_token is null
      and cleanup_storage_removed_at is not null
      and cleanup_last_error is not null
  ) then
    raise exception 'Failed finalization did not release the claim while preserving Storage completion.';
  end if;

  select claim_token, storage_removed_at
    into v_retry_token, v_retry_storage_removed_at
  from public.claim_expired_vehicle_intakes(now() - interval '90 days', 100)
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000006';

  if v_retry_token is null or v_retry_storage_removed_at is null then
    raise exception 'Retry did not recover a record whose Storage object was already removed.';
  end if;

  -- Storage is not removed twice; retry finalizes the Database deletion.
  perform public.finalize_vehicle_intake_cleanup(
    '10000000-0000-0000-0000-000000000006', v_retry_token
  );

  -- Simulate a Storage failure before the object was removed.
  perform public.release_vehicle_intake_cleanup_claim(
    '10000000-0000-0000-0000-000000000007', v_token7,
    'Simulated Storage removal failure.'
  );

  if not exists (
    select 1 from public.vehicle_intakes
    where id = '10000000-0000-0000-0000-000000000007'
      and cleanup_claimed_at is null
      and cleanup_claim_token is null
      and cleanup_storage_removed_at is null
      and cleanup_last_error is not null
  ) then
    raise exception 'Storage failure did not release the claim for retry.';
  end if;

  select claim_token into v_retry_token
  from public.claim_expired_vehicle_intakes(now() - interval '90 days', 100)
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000007';

  if v_retry_token is null then
    raise exception 'Retry did not reclaim a record after Storage failure.';
  end if;

  perform public.mark_vehicle_intake_storage_removed(
    '10000000-0000-0000-0000-000000000007', v_retry_token
  );
  perform public.finalize_vehicle_intake_cleanup(
    '10000000-0000-0000-0000-000000000007', v_retry_token
  );

  if exists (
    select 1 from public.vehicle_intakes
    where id in (
      '10000000-0000-0000-0000-000000000005',
      '10000000-0000-0000-0000-000000000006',
      '10000000-0000-0000-0000-000000000007'
    )
  ) then
    raise exception 'Retry/finalization left an eligible test record behind.';
  end if;
end
$$;


-- Admin reassignment must not orphan an active timer or bypass the
-- one-active-vehicle-per-technician rule.
insert into public.vehicle_intakes (
  id, plate_number, image_path, station_no, received_by, received_at
) values (
  '10000000-0000-0000-0000-000000000010','50H-00010',
  'phase1/test-10.jpg',1,'00000000-0000-0000-0000-000000000001',now()
);

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000010',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000010','in_progress',null
);

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
reset role;
set local role service_role;
do $assert_active_before_reassignment$
declare v_status text;
begin
  select status into v_status
  from public.vehicle_intake_technicians
  where vehicle_intake_id = '10000000-0000-0000-0000-000000000010'
    and technician_id = '00000000-0000-0000-0000-000000000002'
    and unassigned_at is null;
  if v_status <> 'in_progress' then
    raise exception 'Technician should be in_progress before reassignment test; actual=%', v_status;
  end if;
end
$assert_active_before_reassignment$;
set local role authenticated;
-- Restore the Admin JWT subject after switching database roles for the
-- service-role fixture assertion above. Keep the RPC under authenticated.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

do $active_reassignment_guard$
declare
  v_failed boolean := false;
  v_error text;
begin
  begin
    perform public.replace_vehicle_intake_technicians(
      '10000000-0000-0000-0000-000000000010',
      array[]::uuid[]
    );
  exception when others then
    v_failed := true;
    get stacked diagnostics v_error = message_text;
  end;
  if not v_failed
     or v_error not like '%Không thể gỡ kỹ thuật viên đang làm xe%' then
    raise exception 'Active technician reassignment guard failed. error=%', v_error;
  end if;
end
$active_reassignment_guard$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000010','paused','Chờ phụ tùng'
);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000010',
  array[]::uuid[]
);
do $paused_reassignment_allowed$
begin
  if exists (
    select 1 from public.vehicle_intake_technicians
    where vehicle_intake_id = '10000000-0000-0000-0000-000000000010'
      and unassigned_at is null
  ) then
    raise exception 'Admin could not remove a technician after the work was paused.';
  end if;
end
$paused_reassignment_allowed$;


-- Confirmed Admin dispatch pauses the old vehicle with an auditable reason,
-- then assigns the technician to the new vehicle without overlapping timers.
reset role;
insert into public.vehicle_intakes (
  id, plate_number, image_path, station_no, received_by, received_at
) values (
  '10000000-0000-0000-0000-000000000011','50H-00011',
  'phase1/test-11.jpg',1,'00000000-0000-0000-0000-000000000001',now()
);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000010',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000010','in_progress',null
);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);

do $dispatch_confirmation_required$
declare v_failed boolean := false;
begin
  begin
    perform public.admin_dispatch_vehicle_intake_technicians(
      '10000000-0000-0000-0000-000000000011',
      array['00000000-0000-0000-0000-000000000002'::uuid],
      false
    );
  exception when others then
    v_failed := position('Cần xác nhận điều động' in sqlerrm) > 0;
  end;
  if not v_failed then
    raise exception 'Dispatch did not require explicit confirmation for a working technician.';
  end if;
end
$dispatch_confirmation_required$;

select public.admin_dispatch_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000011',
  array['00000000-0000-0000-0000-000000000002'::uuid],
  true
);

do $dispatch_result$
declare
  v_old_status text;
  v_old_reason text;
  v_new_status text;
  v_event_count integer;
begin
  select status, pause_reason into v_old_status, v_old_reason
  from public.vehicle_intake_technicians
  where vehicle_intake_id='10000000-0000-0000-0000-000000000010'
    and technician_id='00000000-0000-0000-0000-000000000002'
    and unassigned_at is null;
  select status into v_new_status
  from public.vehicle_intake_technicians
  where vehicle_intake_id='10000000-0000-0000-0000-000000000011'
    and technician_id='00000000-0000-0000-0000-000000000002'
    and unassigned_at is null;
  select count(*) into v_event_count
  from public.vehicle_intake_technician_events
  where vehicle_intake_id='10000000-0000-0000-0000-000000000010'
    and technician_id='00000000-0000-0000-0000-000000000002'
    and event_type='paused'
    and actor_role='admin'
    and reason='Quản lý điều động';
  if v_old_status <> 'paused' or v_old_reason <> 'Quản lý điều động'
     or v_new_status <> 'assigned' or v_event_count <> 1 then
    raise exception 'Dispatch did not pause old work, preserve reason, and assign new work correctly. old=%, reason=%, new=%, events=%',
      v_old_status, v_old_reason, v_new_status, v_event_count;
  end if;
end
$dispatch_result$;

-- Approved work-role Manager can see workshop intake data and dispatch KTVs,
-- but does not gain Admin privileges or the staff-management capability.
reset role;
insert into public.vehicle_intakes (
  id, plate_number, image_path, station_no, received_by, received_at
) values
  ('10000000-0000-0000-0000-000000000012','50H-00012','phase1/test-12.jpg',1,'00000000-0000-0000-0000-000000000001',now()),
  ('10000000-0000-0000-0000-000000000013','50H-00013','phase1/test-13.jpg',1,'00000000-0000-0000-0000-000000000001',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);

do $manager_read_access$
declare v_intake_count integer; v_tech_count integer;
begin
  if public.is_admin() then
    raise exception 'Workshop Manager must not inherit Admin privileges.';
  end if;
  select count(*) into v_intake_count from public.vehicle_intakes
  where id='10000000-0000-0000-0000-000000000012';
  select count(*) into v_tech_count from public.profiles
  where id='00000000-0000-0000-0000-000000000002'
    and active=true and work_role='technician';
  if v_intake_count <> 1 or v_tech_count <> 1 then
    raise exception 'Manager cannot read workshop vehicle and active technician data. intakes=%, technicians=%',
      v_intake_count, v_tech_count;
  end if;
end
$manager_read_access$;

select public.replace_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000012',
  array['00000000-0000-0000-0000-000000000002'::uuid]
);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000012','in_progress',null
);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',true);
select public.admin_dispatch_vehicle_intake_technicians(
  '10000000-0000-0000-0000-000000000013',
  array['00000000-0000-0000-0000-000000000002'::uuid],
  true
);

do $manager_dispatch_result$
declare v_old_status text; v_old_reason text; v_new_status text; v_event_count integer;
begin
  select status,pause_reason into v_old_status,v_old_reason
  from public.vehicle_intake_technicians
  where vehicle_intake_id='10000000-0000-0000-0000-000000000012'
    and technician_id='00000000-0000-0000-0000-000000000002'
    and unassigned_at is null;
  select status into v_new_status
  from public.vehicle_intake_technicians
  where vehicle_intake_id='10000000-0000-0000-0000-000000000013'
    and technician_id='00000000-0000-0000-0000-000000000002'
    and unassigned_at is null;
  select count(*) into v_event_count
  from public.vehicle_intake_technician_events
  where vehicle_intake_id='10000000-0000-0000-0000-000000000012'
    and technician_id='00000000-0000-0000-0000-000000000002'
    and event_type='paused'
    and actor_role='manager'
    and reason='Quản lý điều động';
  if v_old_status <> 'paused' or v_old_reason <> 'Quản lý điều động'
     or v_new_status <> 'assigned' or v_event_count <> 1 then
    raise exception 'Manager dispatch did not preserve the old timer and audit role. old=%, reason=%, new=%, events=%',
      v_old_status,v_old_reason,v_new_status,v_event_count;
  end if;
end
$manager_dispatch_result$;

do $manager_cannot_manage_staff$
declare v_rows integer;
begin
  update public.profiles set full_name='Manager must not edit staff'
  where id='00000000-0000-0000-0000-000000000002';
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'Workshop Manager unexpectedly changed a technician profile.';
  end if;
  if not exists (
    select 1 from pg_policies
    where schemaname='public'
      and tablename='profiles'
      and cmd = 'UPDATE'
      and coalesce(qual, '') ilike '%admin%'
  ) then
    raise exception 'Admin-scoped staff update policy is missing.';
  end if;
end
$manager_cannot_manage_staff$;

reset role;
rollback;


