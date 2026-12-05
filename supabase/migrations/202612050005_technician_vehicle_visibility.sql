drop policy if exists "intake users read own and admins read all" on public.vehicle_intakes;
create policy "intake users read own admins and assigned technicians"
on public.vehicle_intakes
for select
to authenticated
using (
  received_by = (select auth.uid())
  or exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin' and p.active = true
  )
  or exists (
    select 1 from public.vehicle_intake_technicians a
    where a.vehicle_intake_id = vehicle_intakes.id
      and a.technician_id = (select auth.uid())
  )
);

drop policy if exists "intake users and admins read intake images" on storage.objects;
create policy "intake users admins and assigned technicians read intake images"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or exists (
      select 1 from public.profiles p
      where p.id = (select auth.uid()) and p.role = 'admin' and p.active = true
    )
    or exists (
      select 1
      from public.vehicle_intakes i
      join public.vehicle_intake_technicians a on a.vehicle_intake_id = i.id
      where i.image_path = storage.objects.name
        and a.technician_id = (select auth.uid())
    )
  )
);
