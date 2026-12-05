create table if not exists public.vehicle_intake_technicians (
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  technician_id uuid not null references public.profiles(id) on delete cascade,
  assigned_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  primary key (vehicle_intake_id, technician_id)
);

alter table public.vehicle_intake_technicians enable row level security;

drop policy if exists "admins manage vehicle intake technicians" on public.vehicle_intake_technicians;
create policy "admins manage vehicle intake technicians"
  on public.vehicle_intake_technicians
  for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "technicians read own vehicle assignments" on public.vehicle_intake_technicians;
create policy "technicians read own vehicle assignments"
  on public.vehicle_intake_technicians
  for select
  to authenticated
  using (technician_id = (select auth.uid()));
