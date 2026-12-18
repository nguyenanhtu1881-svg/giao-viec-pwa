#!/usr/bin/env bash
set -euo pipefail

DB_CONTAINER="${DB_CONTAINER:-$(docker ps --filter 'name=supabase_db' --format '{{.ID}}' | head -n 1)}"
test -n "$DB_CONTAINER"

ADMIN_ID="81000000-0000-0000-0000-000000000001"
TECH_ID="81000000-0000-0000-0000-000000000002"
VEHICLE_ID="81000000-0000-0000-0000-000000000010"
TARGET_VEHICLE_ID="81000000-0000-0000-0000-000000000011"
START_LOG="$(mktemp)"
REMOVE_LOG="$(mktemp)"

cleanup() {
  docker exec "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >/dev/null <<SQL
  delete from public.vehicle_intakes where id in ('$VEHICLE_ID', '$TARGET_VEHICLE_ID');
  delete from public.profiles where id in ('$ADMIN_ID', '$TECH_ID');
  delete from auth.users where id in ('$ADMIN_ID', '$TECH_ID');
SQL
  rm -f "$START_LOG" "$REMOVE_LOG"
}
trap cleanup EXIT

docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres <<'SQL'
insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('81000000-0000-0000-0000-000000000001','authenticated','authenticated','reassign-race-admin@example.invalid','',now(),'{}','{}'),
  ('81000000-0000-0000-0000-000000000002','authenticated','authenticated','reassign-race-tech@example.invalid','',now(),'{}','{}');

update public.profiles
set full_name = case id
      when '81000000-0000-0000-0000-000000000001'::uuid then 'Reassign Race Admin'
      else 'Reassign Race Technician'
    end,
    email = case id
      when '81000000-0000-0000-0000-000000000001'::uuid then 'reassign-race-admin@example.invalid'
      else 'reassign-race-tech@example.invalid'
    end,
    role = case when id = '81000000-0000-0000-0000-000000000001'::uuid then 'admin' else 'employee' end,
    active = true,
    work_role = case when id = '81000000-0000-0000-0000-000000000001'::uuid then 'manager' else 'technician' end
where id in ('81000000-0000-0000-0000-000000000001', '81000000-0000-0000-0000-000000000002');

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('81000000-0000-0000-0000-000000000010','50H-81010','reassign-race/a.jpg',1,'81000000-0000-0000-0000-000000000001',now()),
  ('81000000-0000-0000-0000-000000000011','50H-81011','reassign-race/b.jpg',1,'81000000-0000-0000-0000-000000000001',now());

set role authenticated;
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000001',false);
select public.replace_vehicle_intake_technicians(
  '81000000-0000-0000-0000-000000000010',
  array['81000000-0000-0000-0000-000000000002'::uuid]
);
reset role;
SQL

# Session A starts work and holds the technician profile lock until commit.
docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >"$START_LOG" 2>&1 <<'SQL' &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '81000000-0000-0000-0000-000000000010','in_progress',null
);
select pg_sleep(2);
commit;
SQL
START_PID=$!

# Session B dispatches the technician while the Start transaction is in flight.
sleep 0.25
if ! docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >"$REMOVE_LOG" 2>&1 <<'SQL'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000001',true);
select public.admin_dispatch_vehicle_intake_technicians(
  '81000000-0000-0000-0000-000000000011',
  array['81000000-0000-0000-0000-000000000002'::uuid],
  true
);
commit;
SQL
then
  echo "ERROR: dispatch unexpectedly failed while the technician Start request was in flight."
  cat "$START_LOG" "$REMOVE_LOG"
  wait "$START_PID" || true
  exit 1
fi

wait "$START_PID"
if ! grep -q '(1 row)' "$REMOVE_LOG"; then
  echo "ERROR: dispatch failed or returned an unexpected result."
  cat "$START_LOG" "$REMOVE_LOG"
  exit 1
fi

RESULT="$(docker exec -i "$DB_CONTAINER" psql -X -A -t -v ON_ERROR_STOP=1 -U postgres -d postgres <<'SQL'
select
  (select count(*) from public.vehicle_intake_technicians
   where vehicle_intake_id='81000000-0000-0000-0000-000000000010'
     and technician_id='81000000-0000-0000-0000-000000000002'
     and unassigned_at is null and status='paused'
     and pause_reason='Quản lý điều động')
  || ':' ||
  (select count(*) from public.vehicle_intake_technicians
   where vehicle_intake_id='81000000-0000-0000-0000-000000000011'
     and technician_id='81000000-0000-0000-0000-000000000002'
     and unassigned_at is null and status='assigned')
  || ':' ||
  (select count(*) from public.vehicle_intake_technician_events
   where vehicle_intake_id='81000000-0000-0000-0000-000000000010'
     and technician_id='81000000-0000-0000-0000-000000000002'
     and event_type='paused' and reason='Quản lý điều động');
SQL
)"
RESULT="$(printf '%s' "$RESULT" | tr -d '[:space:]')"

if [ "$RESULT" != "1:1:1" ]; then
  echo "ERROR: concurrent dispatch did not pause the active vehicle and assign the new one (observed: $RESULT)."
  cat "$START_LOG" "$REMOVE_LOG"
  exit 1
fi

echo "Concurrent dispatch passed: Start serialized with manager dispatch; old work paused with audit reason and new work assigned."
