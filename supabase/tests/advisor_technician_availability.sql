-- Isolated local-Postgres regression test for advisor technician availability
-- and elapsed active-work time. All fixtures are rolled back.
begin;

-- Reassignment and timer transitions must lock technician profiles before
-- vehicle rows, preventing an Admin/Start race and avoiding lock-order cycles.
do $assignment_lock_order$
declare
  v_definition text;
  v_profile_lock_position integer;
  v_intake_lock_position integer;
begin
  select pg_get_functiondef(
    'public.replace_vehicle_intake_technicians(uuid,uuid[])'::regprocedure
  ) into v_definition;
  v_profile_lock_position := strpos(v_definition, 'perform p.id');
  v_intake_lock_position := strpos(v_definition, 'select i.status, i.cleanup_claimed_at');
  if v_profile_lock_position = 0 or v_intake_lock_position = 0
     or v_profile_lock_position > v_intake_lock_position
     or strpos(
       substring(v_definition from v_profile_lock_position for v_intake_lock_position - v_profile_lock_position),
       'for update'
     ) = 0 then
    raise exception 'Technician reassignment must lock profiles before locking the vehicle intake.';
  end if;
end
$assignment_lock_order$;

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('90000000-0000-0000-0000-000000000001','authenticated','authenticated','advisor-test-admin@example.invalid','',now(),'{}','{}'),
  ('90000000-0000-0000-0000-000000000002','authenticated','authenticated','advisor-test-intake@example.invalid','',now(),'{}','{}'),
  ('90000000-0000-0000-0000-000000000003','authenticated','authenticated','advisor-test-tech@example.invalid','',now(),'{}','{}'),
  ('90000000-0000-0000-0000-000000000004','authenticated','authenticated','advisor-test-outsider@example.invalid','',now(),'{}','{}');

insert into public.profiles (id,full_name,email,role,active,work_role) values
  ('90000000-0000-0000-0000-000000000001','Advisor Test Admin','advisor-test-admin@example.invalid','admin',true,'manager'),
  ('90000000-0000-0000-0000-000000000002','Advisor Test Intake','advisor-test-intake@example.invalid','employee',true,'intake'),
  ('90000000-0000-0000-0000-000000000003','Advisor Test Technician','advisor-test-tech@example.invalid','employee',true,'technician'),
  ('90000000-0000-0000-0000-000000000004','Advisor Test Outsider','advisor-test-outsider@example.invalid','employee',true,'technician')
on conflict (id) do update set
  full_name=excluded.full_name,email=excluded.email,role=excluded.role,
  active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('90000000-0000-0000-0000-000000000010','50H-90010','advisor-test/vehicle.jpg',1,
   '90000000-0000-0000-0000-000000000001',now()),
  ('90000000-0000-0000-0000-000000000011','50H-90011','advisor-test/vehicle-2.jpg',1,
   '90000000-0000-0000-0000-000000000001',now()),
  ('90000000-0000-0000-0000-000000000012','50H-90012','advisor-test/vehicle-3.jpg',1,
   '90000000-0000-0000-0000-000000000001',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000001',true);
select public.replace_vehicle_intake_technicians(
  '90000000-0000-0000-0000-000000000010',
  array['90000000-0000-0000-0000-000000000003'::uuid]
);

-- Only an active intake advisor may read the technician roster.
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
do $advisor_assigned$
declare v_availability text; v_count integer;
begin
  select availability,active_vehicle_count into v_availability,v_count
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_availability <> 'assigned' or v_count <> 1 then
    raise exception 'Advisor roster did not report an assigned technician correctly.';
  end if;
end
$advisor_assigned$;

-- Assignment changes are admin-only; switch back to the admin for this write.
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000001',true);
select public.replace_vehicle_intake_technicians(
  '90000000-0000-0000-0000-000000000011',
  array['90000000-0000-0000-0000-000000000003'::uuid]
);
select public.replace_vehicle_intake_technicians(
  '90000000-0000-0000-0000-000000000012',
  array['90000000-0000-0000-0000-000000000003'::uuid]
);

-- Return to the intake advisor for read-only roster assertions.
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);

-- An active technician without an assignment must remain visible as free.
do $advisor_free$
declare v_availability text; v_count integer;
begin
  select availability,active_vehicle_count into v_availability,v_count
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000004';
  if v_availability <> 'free' or v_count <> 0 then
    raise exception 'Advisor roster did not report an unassigned technician as free.';
  end if;
end
$advisor_free$;

select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000003',true);
-- Start vehicle 1. Starting another vehicle while it is active must fail.
select public.update_vehicle_intake_technician_status(
  '90000000-0000-0000-0000-000000000010','in_progress',null
);
do $one_active_vehicle$
declare v_error text;
begin
  begin
    perform public.update_vehicle_intake_technician_status(
      '90000000-0000-0000-0000-000000000011','in_progress',null
    );
  exception when others then
    get stacked diagnostics v_error = message_text;
  end;
  if v_error is null or v_error not like '%Bạn đang thực hiện xe khác%' then
    raise exception 'Expected the one-active-vehicle guard, got: %', coalesce(v_error,'no error');
  end if;
end
$one_active_vehicle$;

-- Vehicle 1 pauses for parts; vehicle 2 starts; vehicle 3 remains waiting.
select public.update_vehicle_intake_technician_status(
  '90000000-0000-0000-0000-000000000010','paused','Chờ phụ tùng'
);
select public.update_vehicle_intake_technician_status(
  '90000000-0000-0000-0000-000000000011','in_progress',null
);
reset role;
update public.vehicle_intake_technician_events
set created_at = clock_timestamp() - interval '8 seconds'
where id = (
  select id from public.vehicle_intake_technician_events
  where vehicle_intake_id='90000000-0000-0000-0000-000000000010'
    and technician_id='90000000-0000-0000-0000-000000000003'
    and event_type='started'
  order by created_at desc,id desc limit 1
);
update public.vehicle_intake_technician_events
set created_at = clock_timestamp() - interval '3 seconds'
where id = (
  select id from public.vehicle_intake_technician_events
  where vehicle_intake_id='90000000-0000-0000-0000-000000000011'
    and technician_id='90000000-0000-0000-0000-000000000003'
    and event_type='started'
  order by created_at desc,id desc limit 1
);
set local role authenticated;

select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
do $advisor_busy_timer$
declare v_availability text; v_count integer; v_elapsed bigint; v_summary text;
begin
  select availability,active_vehicle_count,active_elapsed_seconds,vehicle_summary
    into v_availability,v_count,v_elapsed,v_summary
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_availability <> 'busy' or v_count <> 3 or v_elapsed < 7
     or v_summary not like '%50H-90010%Tạm dừng%'
     or v_summary not like '%50H-90011%Đang làm%'
     or v_summary not like '%50H-90012%Chờ bắt đầu%' then
    raise exception 'Advisor roster did not show one active vehicle alongside paused and waiting assignments.';
  end if;
end
$advisor_busy_timer$;

select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000003',true);
select public.update_vehicle_intake_technician_status(
  '90000000-0000-0000-0000-000000000011','paused','Chờ phụ tùng'
);
reset role;
update public.vehicle_intake_technician_events
set created_at = clock_timestamp()
where id = (
  select id from public.vehicle_intake_technician_events
  where vehicle_intake_id='90000000-0000-0000-0000-000000000010'
    and technician_id='90000000-0000-0000-0000-000000000003'
    and event_type='paused'
  order by created_at desc,id desc limit 1
);
update public.vehicle_intake_technician_events
set created_at = clock_timestamp()
where id = (
  select id from public.vehicle_intake_technician_events
  where vehicle_intake_id='90000000-0000-0000-0000-000000000011'
    and technician_id='90000000-0000-0000-0000-000000000003'
    and event_type='paused'
  order by created_at desc,id desc limit 1
);
set local role authenticated;

select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
do $advisor_paused_timer$
declare v_availability text; v_elapsed bigint; v_before bigint;
begin
  select availability,active_elapsed_seconds into v_availability,v_elapsed
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_availability <> 'paused' or v_elapsed < 1 then
    raise exception 'Advisor roster did not preserve elapsed time while paused.';
  end if;
  v_before := v_elapsed;
  perform pg_sleep(1.2);
  select active_elapsed_seconds into v_elapsed
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_elapsed <> v_before then
    raise exception 'Elapsed active time continued increasing while technician was paused.';
  end if;
end
$advisor_paused_timer$;

-- Resuming must continue the same accumulated active-work timer.
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000003',true);
select public.update_vehicle_intake_technician_status(
  '90000000-0000-0000-0000-000000000010','in_progress',null
);
-- Pin the resumed event to a known elapsed duration. This avoids depending on
-- transaction-start timestamps or scheduler timing in the CI runner.
reset role;
-- Preserve event order: the prior pause happened 10 seconds ago and the
-- resumed event happened 5 seconds ago. Otherwise the synthetic resumed
-- timestamp could sort before the pause and the test would measure no running
-- interval at all.
update public.vehicle_intake_technician_events
set created_at = clock_timestamp() - interval '10 seconds'
where id = (
  select id from public.vehicle_intake_technician_events
  where vehicle_intake_id='90000000-0000-0000-0000-000000000010'
    and technician_id='90000000-0000-0000-0000-000000000003'
    and event_type='paused'
  order by created_at desc,id desc limit 1
);
update public.vehicle_intake_technician_events
set created_at = clock_timestamp() - interval '5 seconds'
where id = (
  select id from public.vehicle_intake_technician_events
  where vehicle_intake_id='90000000-0000-0000-0000-000000000010'
    and technician_id='90000000-0000-0000-0000-000000000003'
    and event_type='resumed'
  order by created_at desc,id desc limit 1
);
set local role authenticated;
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
do $advisor_resumed_timer$
declare v_availability text; v_before bigint; v_after bigint;
begin
  select availability,active_elapsed_seconds into v_availability,v_before
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_availability <> 'busy' then
    raise exception 'Resuming a paused vehicle must mark the technician busy.';
  end if;
  -- The API exposes whole seconds; wait long enough to cross an integer boundary.
  perform pg_sleep(2.2);
  select active_elapsed_seconds into v_after
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_after <= v_before then
    raise exception 'Elapsed active time did not continue after the technician resumed work.';
  end if;
end
$advisor_resumed_timer$;

-- Completing the resumed vehicle must stop the timer while another vehicle
-- remains paused and assigned to the same technician.
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000003',true);
select public.update_vehicle_intake_technician_status(
  '90000000-0000-0000-0000-000000000010','completed',null
);
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
do $advisor_completed_timer$
declare v_availability text; v_before bigint; v_after bigint;
begin
  select availability,active_elapsed_seconds into v_availability,v_before
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_availability <> 'paused' then
    raise exception 'A technician with only paused assignments must remain paused after completing another vehicle.';
  end if;
  perform pg_sleep(1.2);
  select active_elapsed_seconds into v_after
  from public.get_advisor_technician_status()
  where technician_id='90000000-0000-0000-0000-000000000003';
  if v_after <> v_before then
    raise exception 'Elapsed active time continued increasing after the active vehicle was completed.';
  end if;
end
$advisor_completed_timer$;

-- A non-intake employee must not read the advisor-only roster.
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000004',true);
do $advisor_access_guard$
declare v_failed boolean := false;
begin
  begin
    perform * from public.get_advisor_technician_status();
  exception when others then v_failed := true;
  end;
  if not v_failed then
    raise exception 'A non-advisor employee unexpectedly read the technician roster.';
  end if;
end
$advisor_access_guard$;

-- Technician-side history lookup must use the dedicated covering index so
-- timer reconstruction remains efficient as the event log grows.
do $technician_event_history_index$
begin
  if not exists (
    select 1
    from pg_indexes
    where schemaname = 'public'
      and indexname = 'vehicle_intake_technician_events_technician_created_idx'
  ) then
    raise exception 'Technician event history index is missing.';
  end if;
end
$technician_event_history_index$;

reset role;
rollback;
