-- Deactivated staff must lose direct database access even if an old JWT
-- remains valid until the client signs out or the token expires.
begin;

drop policy if exists "intake users read own admins and assigned technicians" on public.vehicle_intakes;
create policy "intake users read own admins and assigned technicians"
on public.vehicle_intakes
for select
to authenticated
using (
  exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and (
        p.role = 'admin'
        or (
          p.role = 'employee'
          and p.work_role = 'intake'
          and vehicle_intakes.received_by = p.id
        )
        or (
          p.role = 'employee'
          and p.work_role = 'technician'
          and exists (
            select 1
            from public.vehicle_intake_technicians a
            where a.vehicle_intake_id = vehicle_intakes.id
              and a.technician_id = p.id
              and a.unassigned_at is null
          )
        )
      )
  )
);

drop policy if exists "admins read vehicle intake technicians" on public.vehicle_intake_technicians;
create policy "admins read vehicle intake technicians"
on public.vehicle_intake_technicians
for select to authenticated
using (public.is_admin());

drop policy if exists "technicians read own vehicle assignments" on public.vehicle_intake_technicians;
create policy "technicians read own vehicle assignments"
on public.vehicle_intake_technicians
for select to authenticated
using (
  technician_id = (select auth.uid())
  and unassigned_at is null
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'technician'
  )
);

drop policy if exists "intake advisors read assignments for own vehicles" on public.vehicle_intake_technicians;
create policy "intake advisors read assignments for own vehicles"
on public.vehicle_intake_technicians
for select to authenticated
using (public.is_intake_owner_of_vehicle(vehicle_intake_id));

drop policy if exists "admins read vehicle intake technician events" on public.vehicle_intake_technician_events;
create policy "admins read vehicle intake technician events"
on public.vehicle_intake_technician_events
for select to authenticated
using (public.is_admin());

drop policy if exists "technicians read own vehicle intake events" on public.vehicle_intake_technician_events;
create policy "technicians read own vehicle intake events"
on public.vehicle_intake_technician_events
for select to authenticated
using (
  technician_id = (select auth.uid())
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'technician'
  )
);

-- A deactivated technician must not remain visible in an advisor's assigned
-- technician lookup through the profile RLS helper.
create or replace function public.is_technician_on_intake_owned_vehicle(p_technician_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.vehicle_intakes i
    join public.vehicle_intake_technicians a on a.vehicle_intake_id = i.id
    join public.profiles advisor on advisor.id = auth.uid()
    join public.profiles technician on technician.id = a.technician_id
    where i.received_by = auth.uid()
      and a.technician_id = p_technician_id
      and a.unassigned_at is null
      and advisor.active = true
      and advisor.role = 'employee'
      and advisor.work_role = 'intake'
      and technician.active = true
      and technician.role = 'employee'
      and technician.work_role = 'technician'
  );
$function$;

revoke all on function public.is_technician_on_intake_owned_vehicle(uuid) from public, anon;
grant execute on function public.is_technician_on_intake_owned_vehicle(uuid) to authenticated;

drop policy if exists "intake users admins and assigned technicians read intake images" on storage.objects;
create policy "intake users admins and assigned technicians read intake images"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and (
    exists (
      select 1 from public.profiles p
      where p.id = (select auth.uid())
        and p.active = true
        and p.role = 'employee'
        and p.work_role = 'intake'
        and (storage.foldername(name))[1] = p.id::text
    )
    or exists (
      select 1 from public.profiles p
      where p.id = (select auth.uid())
        and p.active = true
        and p.role = 'admin'
    )
    or exists (
      select 1
      from public.profiles p
      join public.vehicle_intake_technicians a on a.technician_id = p.id
      join public.vehicle_intakes i on i.id = a.vehicle_intake_id
      where p.id = (select auth.uid())
        and p.active = true
        and p.role = 'employee'
        and p.work_role = 'technician'
        and a.unassigned_at is null
        and i.image_path = storage.objects.name
    )
  )
);

commit;
