#!/usr/bin/env bash
set -euo pipefail

DB_CONTAINER="${DB_CONTAINER:-$(docker ps --filter 'name=supabase_db' --format '{{.ID}}' | head -n 1)}"
test -n "$DB_CONTAINER"

ADMIN_ID="80000000-0000-0000-0000-000000000001"
TECH_ID="80000000-0000-0000-0000-000000000002"
VEHICLE_A="80000000-0000-0000-0000-000000000010"
VEHICLE_B="80000000-0000-0000-0000-000000000011"
FIRST_LOG="$(mktemp)"
SECOND_LOG="$(mktemp)"

cleanup() {
  docker exec "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >/dev/null <<SQL
  delete from public.vehicle_intakes where id in ('$VEHICLE_A', '$VEHICLE_B');
  delete from public.profiles where id in ('$ADMIN_ID', '$TECH_ID');
  delete from auth.users where id in ('$ADMIN_ID', '$TECH_ID');
SQL
  rm -f "$FIRST_LOG" "$SECOND_LOG"
}
trap cleanup EXIT

docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres <<'SQL'
insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data
) values
  ('80000000-0000-0000-0000-000000000001','authenticated','authenticated','timer-race-admin@example.invalid','',now(),'{}','{}'),
  ('80000000-0000-0000-0000-000000000002','authenticated','authenticated','timer-race-tech@example.invalid','',now(),'{}','{}');

update public.profiles
set full_name = case id
      when '80000000-0000-0000-0000-000000000001'::uuid then 'Timer Race Admin'
      else 'Timer Race Technician'
    end,
    email = case id
      when '80000000-0000-0000-0000-000000000001'::uuid then 'timer-race-admin@example.invalid'
      else 'timer-race-tech@example.invalid'
    end,
    role = case when id = '80000000-0000-0000-0000-000000000001'::uuid then 'admin' else 'employee' end,
    active = true,
    work_role = case when id = '80000000-0000-0000-0000-000000000001'::uuid then 'manager' else 'technician' end
where id in ('80000000-0000-0000-0000-000000000001', '80000000-0000-0000-0000-000000000002');

insert into public.vehicle_intakes
  (id,plate_number,image_path,station_no,received_by,received_at)
values
  ('80000000-0000-0000-0000-000000000010','50H-80010','timer-race/a.jpg',1,'80000000-0000-0000-0000-000000000001',now()),
  ('80000000-0000-0000-0000-000000000011','50H-80011','timer-race/b.jpg',1,'80000000-0000-0000-0000-000000000001',now());

set role authenticated;
select set_config('request.jwt.claim.sub','80000000-0000-0000-0000-000000000001',false);
select public.replace_vehicle_intake_technicians(
  '80000000-0000-0000-0000-000000000010',
  array['80000000-0000-0000-0000-000000000002'::uuid]
);
select public.replace_vehicle_intake_technicians(
  '80000000-0000-0000-0000-000000000011',
  array['80000000-0000-0000-0000-000000000002'::uuid]
);
reset role;
SQL

# Session A acquires the technician profile row lock and keeps it until commit.
docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >"$FIRST_LOG" 2>&1 <<'SQL' &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','80000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '80000000-0000-0000-0000-000000000010','in_progress',null
);
select pg_sleep(2);
commit;
SQL
FIRST_PID=$!

# Session B attempts to start a different vehicle while A still holds the lock.
sleep 0.25
if docker exec -i "$DB_CONTAINER" psql -X -v ON_ERROR_STOP=1 -U postgres -d postgres >"$SECOND_LOG" 2>&1 <<'SQL'
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','80000000-0000-0000-0000-000000000002',true);
select public.update_vehicle_intake_technician_status(
  '80000000-0000-0000-0000-000000000011','in_progress',null
);
commit;
SQL
then
  echo "ERROR: both simultaneous vehicle starts succeeded for one technician."
  cat "$FIRST_LOG" "$SECOND_LOG"
  wait "$FIRST_PID" || true
  exit 1
fi

wait "$FIRST_PID"
if ! grep -q 'Bạn đang thực hiện xe khác' "$SECOND_LOG"; then
  echo "ERROR: the second session failed for an unexpected reason."
  cat "$FIRST_LOG" "$SECOND_LOG"
  exit 1
fi

echo "Concurrent timer race test passed: exactly one vehicle start succeeded."
