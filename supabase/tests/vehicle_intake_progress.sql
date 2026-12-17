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
  ('00000000-0000-0000-0000-000000000004','authenticated','authenticated','phase1-outsider@example.invalid','',now(),'{}','{"full_name":"Phase 1 Outsider"}');

insert into public.profiles (id, full_name, email, role, active, work_role)
values
  ('00000000-0000-0000-0000-000000000001','Phase 1 Admin','phase1-admin@example.invalid','admin',true,'manager'),
  ('00000000-0000-0000-0000-000000000002','Phase 1 Tech 1','phase1-tech1@example.invalid','employee',true,'technician'),
  ('00000000-0000-0000-0000-000000000003','Phase 1 Tech 2','phase1-tech2@example.invalid','employee',true,'technician'),
  ('00000000-0000-0000-0000-000000000004','Phase 1 Outsider','phase1-outsider@example.invalid','employee',true,'technician')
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
  ('10000000-0000-0000-0000-000000000003','50H-00003','phase1/test-3.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '46 days'),
  ('10000000-0000-0000-0000-000000000004','50H-00004','phase1/test-4.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '44 days'),
  ('10000000-0000-0000-0000-000000000005','50H-00005','phase1/test-5.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '46 days'),
  ('10000000-0000-0000-0000-000000000006','50H-00006','phase1/test-6.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '46 days'),
  ('10000000-0000-0000-0000-000000000007','50H-00007','phase1/test-7.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '46 days'),
  ('10000000-0000-0000-0000-000000000008','50H-00008','phase1/test-8.jpg',1,'00000000-0000-0000-0000-000000000001',now() - interval '46 days');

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

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status('10000000-0000-0000-0000-000000000001','in_progress',null);

-- Admin can set urgent/delivery details and inspect busy/free technicians.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.update_vehicle_intake_advisor_details(
  '10000000-0000-0000-0000-000000000001', true, now() + interval '2 hours'
);
do $$
declare v_urgent boolean; v_delivery timestamptz; v_busy integer;
begin
  select is_urgent, expected_delivery_at into v_urgent, v_delivery
  from public.vehicle_intakes where id='10000000-0000-0000-0000-000000000001';
  select count(*) into v_busy
  from public.get_technician_work_status() s
  where s.technician_id='00000000-0000-0000-0000-000000000002'
    and s.work_status='busy'
    and s.plate_number='50H-00001';
  if v_urgent is not true or v_delivery is null or v_busy <> 1 then
    raise exception 'Urgent/delivery fields or technician busy status failed.';
  end if;
end
$$;
-- The database index is a second line of defense even if a future code path
-- attempts to write the assignment table without using the RPC.
reset role;
set local role service_role;
do $$
declare v_failed boolean := false;
begin
  begin
    update public.vehicle_intake_technicians
    set status = 'in_progress', pause_reason = null
    where vehicle_intake_id = '10000000-0000-0000-0000-000000000002'
      and technician_id = '00000000-0000-0000-0000-000000000002';
  exception when unique_violation then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Unique active-vehicle index did not reject a second running vehicle.';
  end if;
end
$$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);

-- Starting another assigned vehicle while vehicle 1 is running must be rejected.
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.update_vehicle_intake_technician_status(
      '10000000-0000-0000-0000-000000000002','in_progress',null
    );
  exception when others then
    v_failed := position('Bạn đang thực hiện một xe khác' in sqlerrm) > 0;
  end;
  if not v_failed then
    raise exception 'Technician was allowed to run two vehicles at once.';
  end if;
end
$$;

-- Pausing vehicle 1 frees the slot; vehicle 2 can now start.
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','paused','Chờ phụ tùng'
);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000002','in_progress',null
);

-- Resuming vehicle 1 while vehicle 2 is still running must be rejected.
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.update_vehicle_intake_technician_status(
      '10000000-0000-0000-0000-000000000001','in_progress',null
    );
  exception when others then
    v_failed := position('Bạn đang thực hiện một xe khác' in sqlerrm) > 0;
  end;
  if not v_failed then
    raise exception 'Technician resumed a paused vehicle while another vehicle was running.';
  end if;
end
$$;

-- Pausing vehicle 2 frees the slot, so vehicle 1 may resume.
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000002','paused','Chờ kiểm tra'
);
select public.update_vehicle_intake_technician_status(
  '10000000-0000-0000-0000-000000000001','in_progress',null
);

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
end
$$;

reset role;
set local role service_role;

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
    select * from public.claim_expired_vehicle_intakes(now() - interval '45 days', 100)
  loop
    if v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000003' then
      raise exception 'Cleanup claimed a vehicle with an unfinished technician.';
    end if;
    if v_claim.vehicle_intake_id = '10000000-0000-0000-0000-000000000004' then
      raise exception 'Cleanup claimed a vehicle younger than 45 days.';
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
    raise exception 'Cleanup did not claim all eligible, completed vehicles older than 45 days.';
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
  from public.claim_expired_vehicle_intakes(now() - interval '45 days', 100)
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
  from public.claim_expired_vehicle_intakes(now() - interval '45 days', 100)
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


-- Outside-purchase parts: the assigned advisor can update the list; warehouse can
-- read only the purchase queue through the guarded RPC.
reset role;
set local role service_role;
update public.vehicle_intakes
set status = 'assigned',
    closed_at = null,
    admin_closed_at = null,
    admin_closed_by = null,
    cleanup_claimed_at = null,
    cleanup_claim_token = null,
    received_by = '00000000-0000-0000-0000-000000000004'
where id = '10000000-0000-0000-0000-000000000001';
update public.profiles set work_role = 'intake'
where id = '00000000-0000-0000-0000-000000000004';
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
select public.update_vehicle_intake_outside_parts(
  '10000000-0000-0000-0000-000000000001',
  array['Lọc nhiên liệu','Dây curoa','Lọc nhiên liệu']
);
do $$
begin
  if not exists (
    select 1 from public.vehicle_intakes
    where id = '10000000-0000-0000-0000-000000000001'
      and outside_parts = array['Dây curoa','Lọc nhiên liệu']::text[]
  ) then
    raise exception 'Advisor outside-parts update did not normalize and save the list.';
  end if;
end
$$;
reset role;
set local role service_role;
update public.profiles set work_role = 'warehouse'
where id = '00000000-0000-0000-0000-000000000004';
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
do $$
declare v_rows integer;
begin
  select count(*) into v_rows
  from public.get_outside_parts_purchase_queue() q
  where q.vehicle_intake_id = '10000000-0000-0000-0000-000000000001'
    and q.advisor_name = 'Phase 1 Outsider'
    and q.outside_parts = array['Dây curoa','Lọc nhiên liệu']::text[];
  if v_rows <> 1 then
    raise exception 'Warehouse queue did not expose the expected minimal purchase record.';
  end if;
end
$$;

-- Warehouse can mark a specific part purchased; the queue returns the updated state.
select public.set_outside_part_purchased(
  '10000000-0000-0000-0000-000000000001',
  'Dây curoa',
  true
);
do $$
begin
  if not exists (
    select 1 from public.vehicle_intakes
    where id = '10000000-0000-0000-0000-000000000001'
      and outside_parts_purchased = array['Dây curoa']::text[]
  ) then
    raise exception 'Warehouse purchased status was not saved for the selected part.';
  end if;
  if not exists (
    select 1 from public.get_outside_parts_purchase_queue() q
    where q.vehicle_intake_id = '10000000-0000-0000-0000-000000000001'
      and q.outside_parts_purchased = array['Dây curoa']::text[]
  ) then
    raise exception 'Warehouse queue did not return the purchased status.';
  end if;
end
$$;

-- The assigned advisor can see the purchased status, and changing the parts list
-- automatically removes status for parts that are no longer required.
reset role;
set local role service_role;
update public.profiles set work_role = 'intake'
where id = '00000000-0000-0000-0000-000000000004';
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
select public.update_vehicle_intake_outside_parts(
  '10000000-0000-0000-0000-000000000001',
  array['Lọc nhiên liệu']::text[]
);
do $$
begin
  if not exists (
    select 1 from public.vehicle_intakes
    where id = '10000000-0000-0000-0000-000000000001'
      and outside_parts_purchased = '{}'::text[]
  ) then
    raise exception 'Removing a requested part did not clear its stale purchased status.';
  end if;
end
$$;

reset role;
rollback;
