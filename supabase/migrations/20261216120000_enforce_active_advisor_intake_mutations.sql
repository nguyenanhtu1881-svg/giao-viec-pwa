-- A disabled intake advisor must not create intake rows or mutate intake
-- images with an old JWT. Enforce active role checks in Storage and table RLS.
begin;

drop policy if exists "intake users create own vehicle intake" on public.vehicle_intakes;
create policy "intake users create own vehicle intake"
on public.vehicle_intakes
for insert
to authenticated
with check (
  received_by = (select auth.uid())
  and exists (
    select 1
    from public.profiles p
    join public.intake_station_users s on s.profile_id = p.id
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
      and s.station_no = vehicle_intakes.station_no
  )
);

drop policy if exists "intake users upload own intake images" on storage.objects;
create policy "intake users upload own intake images"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'vehicle-intakes'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and exists (
    select 1
    from public.profiles p
    join public.intake_station_users s on s.profile_id = p.id
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
  )
);

drop policy if exists "intake users delete own intake images" on storage.objects;
create policy "intake users delete own intake images"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
  )
);

commit;
