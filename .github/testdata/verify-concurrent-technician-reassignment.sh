#!/usr/bin/env bash
set -euo pipefail

DB_CONTAINER="${DB_CONTAINER:-$(docker ps --filter 'name=supabase_db' --format '{{.ID}}' | head -n 1)}"
test -n "$DB_CONTAINER"

ADMIN_ID="81000000-0000-0000-0000-000000000001"
TECH_ID="81000000-0000-0000-0000-000000000002"
VEHICLE_ID="81000000-0000-0000-0000-000000000010"
START_LOG="$(mktemp)"
REMOVE_LOG="$(mktemp)"

cleanup() {
  docker exec "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >/dev/null <<SQL
  delete from public.vehicle_intakes where id = '$VEHICLE_ID';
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

insert into public.profiles (id,full_name,email,role,active,work_role) values
  ('81000000-0000-0000-0000-000000000001','Reassign Race Admin','reassign-race-admin@example.invalid','admin',true,'manager'),
  ('81000000-0000-0000-0000-000000000002','Reassign Race Technician','reassign-race-tech@example.invalid','employee',true,'technician');

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('81000000-0000-0000-0000-000000000010','50H-81010','reassign-race/a.jpg',1,'81000000-0000-0000-0000-000000000001',now());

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

# Session B tries to remove the technician while the start transaction is in flight.
sleep 0.25
if docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >"$REMOVE_LOG" 2>&1 <<'SQL'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000001',true);
select public.replace_vehicle_intake_technicians(
  '81000000-0000-0000-0000-000000000010',
  array[]::uuid[]
);
commit;
SQL
then
  echo "ERROR: reassignment removed a technician whose Start request was in flight."
  cat "$START_LOG" "$REMOVE_LOG"
  wait "$START_PID" || true
  exit 1
fi

wait "$START_PID"
if ! grep -q 'Không thể gỡ kỹ thuật viên đang làm xe' "$REMOVE_LOG"; then
  echo "ERROR: reassignment failed for an unexpected reason."
  cat "$START_LOG" "$REMOVE_LOG"
  exit 1
fi

docker exec "$DB_CONTAINER" psql -X -A -t -v ON_ERROR_STOP=1 -U postgres -d postgres <<'SQL' > /tmp/reassign-race-verification.txt
select
  (select count(*) from public.vehicle_intake_technicians
   where vehicle_intake_id='81000000-0000-0000-0000-000000000010'
     and technician_id='81000000-0000-0000-0000-000000000002'
     and unassigned_at is null and status='in_progress')
  || ':' ||
  (select count(*) from public.vehicle_intake_technician_events
   where vehicle_intake_id='81000000-0000-0000-0000-000000000010'
     and technician_id='81000000-0000-0000-0000-000000000002'
     and event_type='started');
SQL

if ! grep -qx '1:1' /tmp/reassign-race-verification.txt; then
  echo "ERROR: active assignment or its start event was lost during reassignment race."
  cat /tmp/reassign-race-verification.txt "$START_LOG" "$REMOVE_LOG"
  exit 1
fi

rm -f /tmp/reassign-race-verification.txt
echo "Concurrent reassignment guard passed: active technician remains assigned and timer history is intact."
