-- Preserve legacy intake-image cleanup while preventing deletion of registered attachments.
begin;

drop policy if exists "intake users delete own intake images" on storage.objects;
drop policy if exists "intake users delete own legacy intake images" on storage.objects;
create policy "intake users delete own intake images"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  -- Legacy intake photos are stored directly under the advisor UID. New vehicle
  -- uploads use UID/vehicle-id/file; permit cleanup only while no attachment
  -- metadata row references the object (for a failed metadata insert).
  and (
    coalesce(array_length(storage.foldername(name), 1), 0) = 1
    or (
      array_length(storage.foldername(name), 1) = 2
      and not exists (
        select 1
        from public.vehicle_intake_attachments a
        where a.storage_path = storage.objects.name
      )
    )
  )
  -- An old JWT must not let a deactivated or reassigned advisor delete images.
  and exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
  )
);

commit;
