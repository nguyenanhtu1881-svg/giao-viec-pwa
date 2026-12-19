-- Add multiple private documents per vehicle without weakening advisor ownership.
begin;

create table public.vehicle_intake_attachments (
  id uuid primary key default gen_random_uuid(),
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  document_type text not null check (document_type in ('plate','quotation','repair_order','inspection')),
  storage_path text not null unique,
  file_name text not null check (length(btrim(file_name)) between 1 and 255),
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp')),
  file_size_bytes integer not null check (file_size_bytes between 1 and 8388608),
  uploaded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  constraint vehicle_intake_attachments_path_owner
    check (split_part(storage_path,'/',1)=uploaded_by::text)
);

create index vehicle_intake_attachments_intake_created_idx
  on public.vehicle_intake_attachments(vehicle_intake_id,created_at desc,id desc);
create index vehicle_intake_attachments_uploader_idx
  on public.vehicle_intake_attachments(uploaded_by,created_at desc);

alter table public.vehicle_intake_attachments enable row level security;

create policy "permitted workshop roles read vehicle attachments"
on public.vehicle_intake_attachments
for select to authenticated
using (
  public.is_admin()
  or public.is_active_workshop_manager()
  or public.is_intake_owner_of_vehicle(vehicle_intake_id)
  or (
    document_type='quotation'
    and public.is_active_warehouse_staff()
  )
  or exists (
    select 1
    from public.vehicle_intake_technicians a
    join public.profiles p on p.id=a.technician_id
    where a.vehicle_intake_id=vehicle_intake_attachments.vehicle_intake_id
      and a.technician_id=(select auth.uid())
      and a.unassigned_at is null
      and p.active=true and p.role='employee' and p.work_role='technician'
  )
);

create policy "owning advisor adds vehicle attachments"
on public.vehicle_intake_attachments
for insert to authenticated
with check (
  uploaded_by=(select auth.uid())
  and public.is_intake_owner_of_vehicle(vehicle_intake_id)
  and document_type in ('plate','quotation','repair_order','inspection')
  and split_part(storage_path,'/',1)=(select auth.uid())::text
);

grant select,insert on public.vehicle_intake_attachments to authenticated;
revoke update,delete on public.vehicle_intake_attachments from public,anon,authenticated;

-- Storage access is derived from the attachment row, never from a guessed path.
create policy "permitted workshop roles read vehicle attachment objects"
on storage.objects
for select to authenticated
using (
  bucket_id='vehicle-intakes'
  and exists (
    select 1
    from public.vehicle_intake_attachments a
    where a.storage_path=storage.objects.name
      and (
        public.is_admin()
        or public.is_active_workshop_manager()
        or public.is_intake_owner_of_vehicle(a.vehicle_intake_id)
        or (a.document_type='quotation' and public.is_active_warehouse_staff())
        or exists (
          select 1
          from public.vehicle_intake_technicians t
          join public.profiles p on p.id=t.technician_id
          where t.vehicle_intake_id=a.vehicle_intake_id
            and t.technician_id=(select auth.uid())
            and t.unassigned_at is null
            and p.active=true and p.role='employee' and p.work_role='technician'
        )
      )
  )
);

commit;
