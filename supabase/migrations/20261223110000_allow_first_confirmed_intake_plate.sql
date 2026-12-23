-- Allow an advisor to confirm the first plate number when the intake was created without one.
-- The audit row keeps old_plate_number NULL to represent the previously blank value.
begin;

alter table public.vehicle_intake_plate_changes
  alter column old_plate_number drop not null;

commit;
