-- Persist private vehicle documents and quotation revisions per intake.
-- This migration must precede the Storage deletion policy that checks registered paths.
begin;

create table if not exists public.vehicle_intake_attachments (
  id uuid primary key default gen_random_uuid(),
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  document_type text not null check (document_type in ('plate','quotation','repair_order','inspection')),
  storage_path text not null unique,
  file_name text not null check (char_length(file_name) between 1 and 255),
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp')),
  file_size_bytes bigint not null check (file_size_bytes > 0 and file_size_bytes <= 8388608),
  uploaded_by uuid not null references public.profiles(id),
  uploaded_by_name text not null default '',
  created_at timestamptz not null default now(),
  constraint vehicle_intake_attachments_storage_path_matches_owner
    check (storage_path like uploaded_by::text || '/' || vehicle_intake_id::text || '/%')
);

create index if not exists vehicle_intake_attachments_vehicle_created_idx
  on public.vehicle_intake_attachments(vehicle_intake_id, created_at desc);

create index if not exists vehicle_intake_attachments_uploader_created_idx
  on public.vehicle_intake_attachments(uploaded_by, created_at desc);

create or replace function public.set_vehicle_intake_attachment_uploader_name()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  select coalesce(nullif(btrim(p.full_name), ''), 'Nhân viên')
    into new.uploaded_by_name
  from public.profiles p
  where p.id = new.uploaded_by;

  if new.uploaded_by_name is null then
    raise exception 'Không tìm thấy hồ sơ nhân viên tải ảnh.';
  end if;

  return new;
end;
$$;

drop trigger if exists set_vehicle_intake_attachment_uploader_name
  on public.vehicle_intake_attachments;
create trigger set_vehicle_intake_attachment_uploader_name
before insert on public.vehicle_intake_attachments
for each row execute function public.set_vehicle_intake_attachment_uploader_name();

alter table public.vehicle_intake_attachments enable row level security;

drop policy if exists "vehicle attachments read permitted vehicle documents"
  on public.vehicle_intake_attachments;
create policy "vehicle attachments read permitted vehicle documents"
on public.vehicle_intake_attachments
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
        or (p.role = 'employee' and p.work_role = 'manager')
        or (
          p.role = 'employee'
          and p.work_role = 'intake'
          and exists (
            select 1 from public.vehicle_intakes vi
            where vi.id = vehicle_intake_attachments.vehicle_intake_id
              and vi.received_by = (select auth.uid())
          )
        )
        or (
          p.role = 'employee'
          and p.work_role = 'technician'
          and exists (
            select 1 from public.vehicle_intake_technicians vit
            where vit.vehicle_intake_id = vehicle_intake_attachments.vehicle_intake_id
              and vit.technician_id = (select auth.uid())
          )
        )
        or (
          p.role = 'employee'
          and p.work_role = 'warehouse'
          and vehicle_intake_attachments.document_type = 'quotation'
        )
      )
  )
);

drop policy if exists "active intake advisors append own vehicle attachments"
  on public.vehicle_intake_attachments;
create policy "active intake advisors append own vehicle attachments"
on public.vehicle_intake_attachments
for insert
to authenticated
with check (
  uploaded_by = (select auth.uid())
  and exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
  )
  and exists (
    select 1
    from public.vehicle_intakes vi
    where vi.id = vehicle_intake_attachments.vehicle_intake_id
      and vi.received_by = (select auth.uid())
      and vi.status <> 'closed'
  )
);

grant select, insert on public.vehicle_intake_attachments to authenticated;


-- Keep the legacy UID-root intake upload path, while constraining nested uploads
-- to an active advisor's own open vehicle.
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
    where p.id = (select auth.uid())
      and p.active = true
      and p.role = 'employee'
      and p.work_role = 'intake'
  )
  and exists (
    select 1 from public.intake_station_users s
    where s.profile_id = (select auth.uid())
  )
  and (
    coalesce(array_length(storage.foldername(name), 1), 0) = 1
    or (
      array_length(storage.foldername(name), 1) = 2
      and exists (
        select 1 from public.vehicle_intakes vi
        where vi.id::text = (storage.foldername(name))[2]
          and vi.received_by = (select auth.uid())
          and vi.status <> 'closed'
      )
    )
  )
);

-- Storage reads mirror the attachment-table RLS policy exactly. This gives
-- signed-URL access only when the caller can read the corresponding metadata.
drop policy if exists "permitted users read registered vehicle attachments" on storage.objects;
create policy "permitted users read registered vehicle attachments"
on storage.objects
for select
to authenticated
using (
  bucket_id = 'vehicle-intakes'
  and exists (
    select 1
    from public.vehicle_intake_attachments a
    where a.storage_path = storage.objects.name
  )
);

alter table public.profile_notifications drop constraint if exists profile_notifications_notification_type_check;
alter table public.profile_notifications add constraint profile_notifications_notification_type_check check (notification_type in ('quotation_missing','external_part_order_pending','quotation_updated'));
create or replace function public.notify_managers_quotation_upload()
returns trigger language plpgsql security definer set search_path = '' as $
declare
  v_plate text;
  v_name text;
begin
  if new.document_type <> 'quotation' then return new; end if;
  select i.plate_number into v_plate from public.vehicle_intakes i where i.id=new.vehicle_intake_id;
  select p.full_name into v_name from public.profiles p where p.id=new.uploaded_by;
  insert into public.profile_notifications(recipient_id,vehicle_intake_id,notification_type,vehicle_plate,title,body)
  select p.id,new.vehicle_intake_id,'quotation_updated',coalesce(v_plate,''),
    'CVDV cập nhật báo giá',
    coalesce(v_name,'CVDV')||' đã bổ sung ảnh báo giá: '||new.file_name
  from public.profiles p
  where p.active=true and (p.role='admin' or (p.role='employee' and p.work_role='manager'))
    and p.id<>new.uploaded_by;
  return new;
end;
$;
revoke all on function public.notify_managers_quotation_upload() from public,anon,authenticated;
drop trigger if exists notify_managers_quotation_upload on public.vehicle_intake_attachments;
create trigger notify_managers_quotation_upload after insert on public.vehicle_intake_attachments
for each row execute function public.notify_managers_quotation_upload();

commit;
