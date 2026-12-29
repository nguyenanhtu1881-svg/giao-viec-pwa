-- The historical production baseline includes this table; clean rebuilds must too.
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
 check (storage_path like (uploaded_by::text || '/' || vehicle_intake_id::text || '/%'))
);
alter table public.vehicle_intake_attachments enable row level security;
create index if not exists vehicle_intake_attachments_vehicle_created_idx on public.vehicle_intake_attachments(vehicle_intake_id,created_at desc);
create index if not exists vehicle_intake_attachments_uploader_created_idx on public.vehicle_intake_attachments(uploaded_by,created_at desc);
-- Ensure clean installations have the notification inbox before installing triggers.
create table if not exists public.profile_notifications (
 id uuid primary key default gen_random_uuid(),
 recipient_id uuid not null references public.profiles(id) on delete cascade,
 vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
 notification_type text not null,
 vehicle_plate text not null,
 title text not null,
 body text not null,
 created_at timestamptz not null default now(),
 read_at timestamptz
);
alter table public.profile_notifications enable row level security;
drop policy if exists "users read their own notifications" on public.profile_notifications;
create policy "users read their own notifications" on public.profile_notifications for select to authenticated using (recipient_id = (select auth.uid()));
drop policy if exists "users mark their own notifications read" on public.profile_notifications;
create policy "users mark their own notifications read" on public.profile_notifications for update to authenticated using (recipient_id = (select auth.uid())) with check (recipient_id = (select auth.uid()));
grant select, update on public.profile_notifications to authenticated;
-- Preserve existing notification types and add quotation updates.
alter table public.profile_notifications drop constraint if exists profile_notifications_notification_type_check;
alter table public.profile_notifications add constraint profile_notifications_notification_type_check
check (notification_type in ('quotation_missing','external_part_order_pending','quotation_updated'));

create or replace function public.notify_managers_quotation_upload()
returns trigger language plpgsql security definer set search_path = '' as $$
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
$$;
revoke all on function public.notify_managers_quotation_upload() from public,anon,authenticated;
drop trigger if exists notify_managers_quotation_upload on public.vehicle_intake_attachments;
create trigger notify_managers_quotation_upload after insert on public.vehicle_intake_attachments
for each row execute function public.notify_managers_quotation_upload();
