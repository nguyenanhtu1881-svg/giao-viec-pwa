-- Preserve legacy intake-image cleanup while preventing deletion of registered attachments.
begin;

drop policy if exists "intake users delete own intake images" on storage.objects;
create policy "intake users delete own legacy intake images"
on storage.objects
for delete
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  -- Legacy intake photos are stored directly under the advisor UID.
  -- Multi-document vehicle attachments use UID/vehicle-id/file and are immutable.
  and coalesce(array_length(storage.foldername(name), 1), 0) = 1
);

commit;
