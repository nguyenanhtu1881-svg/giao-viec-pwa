-- Vehicle attachments stay private to the owning advisor and permitted workshop roles.
begin;

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data) values
 ('96000000-0000-0000-0000-000000000001','authenticated','authenticated','attach-admin@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000002','authenticated','authenticated','attach-advisor-a@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000003','authenticated','authenticated','attach-advisor-b@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000004','authenticated','authenticated','attach-tech@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000005','authenticated','authenticated','attach-warehouse@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000006','authenticated','authenticated','attach-manager@example.invalid','',now(),'{}','{}');

insert into public.profiles(id,full_name,email,role,active,work_role) values
 ('96000000-0000-0000-0000-000000000001','Attachment Admin','attach-admin@example.invalid','admin',true,'manager'),
 ('96000000-0000-0000-0000-000000000002','Advisor A','attach-advisor-a@example.invalid','employee',true,'intake'),
 ('96000000-0000-0000-0000-000000000003','Advisor B','attach-advisor-b@example.invalid','employee',true,'intake'),
 ('96000000-0000-0000-0000-000000000004','Assigned Tech','attach-tech@example.invalid','employee',true,'technician'),
 ('96000000-0000-0000-0000-000000000005','Warehouse','attach-warehouse@example.invalid','employee',true,'warehouse'),
 ('96000000-0000-0000-0000-000000000006','Workshop Manager','attach-manager@example.invalid','employee',true,'manager')
on conflict(id) do update set full_name=excluded.full_name,email=excluded.email,role=excluded.role,active=excluded.active,work_role=excluded.work_role;

-- Both advisors are registered intake stations for real Storage upload-policy tests.
insert into public.intake_station_users(profile_id,station_no) values
 ('96000000-0000-0000-0000-000000000002',3),
 ('96000000-0000-0000-0000-000000000003',4);

insert into public.vehicle_intakes(id,plate_number,image_path,station_no,received_by,received_at)
values
 ('96000000-0000-0000-0000-000000000010','50H-96010','96000000-0000-0000-0000-000000000002/original-a.jpg',1,'96000000-0000-0000-0000-000000000002',now()),
 ('96000000-0000-0000-0000-000000000011','50H-96011','96000000-0000-0000-0000-000000000003/original-b.jpg',2,'96000000-0000-0000-0000-000000000003',now());

insert into public.vehicle_intake_technicians(vehicle_intake_id,technician_id,assigned_by)
values('96000000-0000-0000-0000-000000000010','96000000-0000-0000-0000-000000000004','96000000-0000-0000-0000-000000000001');

insert into public.vehicle_intake_attachments(id,vehicle_intake_id,document_type,storage_path,file_name,mime_type,file_size_bytes,uploaded_by)
values
 ('96000000-0000-0000-0000-000000000020','96000000-0000-0000-0000-000000000010','quotation','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/quote.jpg','quote.jpg','image/jpeg',1024,'96000000-0000-0000-0000-000000000002'),
 ('96000000-0000-0000-0000-000000000021','96000000-0000-0000-0000-000000000010','repair_order','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/repair.jpg','repair.jpg','image/jpeg',1024,'96000000-0000-0000-0000-000000000002'),
 ('96000000-0000-0000-0000-000000000022','96000000-0000-0000-0000-000000000010','plate','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/plate.jpg','plate.jpg','image/jpeg',1024,'96000000-0000-0000-0000-000000000002'),
 ('96000000-0000-0000-0000-000000000023','96000000-0000-0000-0000-000000000011','quotation','96000000-0000-0000-0000-000000000003/96000000-0000-0000-0000-000000000011/quote-b.jpg','quote-b.jpg','image/jpeg',1024,'96000000-0000-0000-0000-000000000003');

insert into storage.objects(bucket_id,name) values
 ('vehicle-intakes','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/quote.jpg'),
 ('vehicle-intakes','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/repair.jpg'),
 ('vehicle-intakes','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/plate.jpg'),
 ('vehicle-intakes','96000000-0000-0000-0000-000000000003/96000000-0000-0000-0000-000000000011/quote-b.jpg'),
 ('vehicle-intakes','96000000-0000-0000-0000-000000000002/original-a.jpg');

-- Storage API deletion policy must permit only active intake users to delete
-- legacy UID-root files, never registered vehicle attachment paths.
do $storage_delete_policy$
declare v_qual text;
begin
 select qual into v_qual
 from pg_policies
 where schemaname='storage'
   and tablename='objects'
   and policyname='intake users delete own intake images'
   and cmd='DELETE';
 if v_qual is null
    or v_qual not ilike '%array_length%'
    or v_qual not ilike '%active%'
    or v_qual not ilike '%work_role%'
    or v_qual not ilike '%intake%'
    or v_qual not ilike '%vehicle_intake_attachments%'
    or v_qual not ilike '%not%exists%' then
  raise exception 'Image delete policy must restrict deletion to active intake users and allow nested cleanup only for unregistered objects.';
 end if;
end
$storage_delete_policy$;

-- Attachment storage reads must follow the metadata RLS boundary, and nested
-- upload policy must require an active intake role plus an owned open vehicle.
do $storage_access_policy$
declare v_read text; v_insert text;
begin
 select qual into v_read from pg_policies
 where schemaname='storage' and tablename='objects'
   and policyname='permitted users read registered vehicle attachments' and cmd='SELECT';
 select with_check into v_insert from pg_policies
 where schemaname='storage' and tablename='objects'
   and policyname='intake users upload own intake images' and cmd='INSERT';
 if v_read is null or v_read not ilike '%vehicle_intake_attachments%'
    or v_insert is null or v_insert not ilike '%work_role%'
    or v_insert not ilike '%vehicle_intakes%' then
   raise exception 'Storage read/upload policies do not enforce registered attachment and active advisor ownership boundaries.';
 end if;
end
$storage_access_policy$;

-- Owning advisor can read and upload only to their own vehicle.
set local role authenticated;
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000002',true);
do $owner$
declare v_count integer; v_storage integer;
begin
 select count(*) into v_count from public.vehicle_intake_attachments;
 select count(*) into v_storage from storage.objects where bucket_id='vehicle-intakes' and name like '96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/%';
 if v_count<>3 or v_storage<>3 then raise exception 'Owner should see all 3 own attachments and objects; rows %, objects %.',v_count,v_storage; end if;
 insert into public.vehicle_intake_attachments(vehicle_intake_id,document_type,storage_path,file_name,mime_type,file_size_bytes,uploaded_by)
 values('96000000-0000-0000-0000-000000000010','quotation','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/quote-revision-2.jpg','quote-revision-2.jpg','image/jpeg',1024,'96000000-0000-0000-0000-000000000002');
 insert into storage.objects(bucket_id,name)
 values('vehicle-intakes','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/quote-revision-2.jpg');
 if (select count(*) from public.vehicle_intake_attachments where vehicle_intake_id='96000000-0000-0000-0000-000000000010' and document_type='quotation')<>2 then
  raise exception 'Advisor must be able to append a second quotation image without replacing the first.';
 end if;
 if (select uploaded_by_name from public.vehicle_intake_attachments where storage_path='96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/quote-revision-2.jpg')<>'Advisor A' then
  raise exception 'Each appended quotation image must preserve the uploader display name.';
 end if;
 insert into storage.objects(bucket_id,name)
 values('vehicle-intakes','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/new-owner-upload.jpg');
 if not exists(select 1 from storage.objects where bucket_id='vehicle-intakes' and name='96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/new-owner-upload.jpg') then
  raise exception 'Owning advisor could not upload an object to their own storage prefix.';
 end if;
 -- Supabase Storage protects storage.objects from direct SQL DELETE, so verify
 -- the effective policy definition here; actual object deletion must use Storage API.
 begin
  insert into public.vehicle_intake_attachments(vehicle_intake_id,document_type,storage_path,file_name,mime_type,file_size_bytes,uploaded_by)
  values('96000000-0000-0000-0000-000000000011','quotation','96000000-0000-0000-0000-000000000002/foreign/forbidden.jpg','forbidden.jpg','image/jpeg',1024,'96000000-0000-0000-0000-000000000002');
  raise exception 'Advisor inserted attachment for another advisor vehicle.';
 exception when insufficient_privilege then null;
 end;
end
$owner$;

-- Unrelated advisor cannot enumerate another advisor's attachment rows or objects.
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000003',true);
do $other_advisor$
declare v_count integer; v_storage integer;
begin
 select count(*) into v_count from public.vehicle_intake_attachments where vehicle_intake_id='96000000-0000-0000-0000-000000000010';
 select count(*) into v_storage from storage.objects where bucket_id='vehicle-intakes' and name like '96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/%';
 if v_count<>0 or v_storage<>0 then raise exception 'Unrelated advisor can read another advisor attachment or object.'; end if;
 begin
  insert into storage.objects(bucket_id,name)
  values('vehicle-intakes','96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/forbidden-cross-account-upload.jpg');
  raise exception 'Unrelated advisor uploaded into another account storage prefix.';
 exception when insufficient_privilege then null;
 end;
end
$other_advisor$;

-- Warehouse can read only quotation attachments for picking; not repair orders or plate images.
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000005',true);
do $warehouse$
declare v_count integer; v_storage integer;
begin
 select count(*) into v_count from public.vehicle_intake_attachments where vehicle_intake_id='96000000-0000-0000-0000-000000000010';
 select count(*) into v_storage from storage.objects where bucket_id='vehicle-intakes' and name like '96000000-0000-0000-0000-000000000002/96000000-0000-0000-0000-000000000010/%';
 if v_count<>2 or v_storage<>2 then raise exception 'Warehouse should see all quotation versions only; rows %, objects %.',v_count,v_storage; end if;
end
$warehouse$;

-- Assigned technician can read all documents on their assigned vehicle only.
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000004',true);
do $technician$
declare v_count integer;
begin
 select count(*) into v_count from public.vehicle_intake_attachments where vehicle_intake_id='96000000-0000-0000-0000-000000000010';
 if v_count<>4 then raise exception 'Assigned technician should see all documents on their vehicle, including appended quotation versions.'; end if;
 select count(*) into v_count
 from storage.objects s
 join public.vehicle_intake_attachments a on a.storage_path=s.name
 where s.bucket_id='vehicle-intakes' and a.vehicle_intake_id='96000000-0000-0000-0000-000000000010';
 if v_count<>4 then raise exception 'Assigned technician should read all 4 registered attachment objects.'; end if;
 select count(*) into v_count from public.vehicle_intake_attachments where vehicle_intake_id='96000000-0000-0000-0000-000000000011';
 if v_count<>0 then raise exception 'Technician can see another vehicle attachments.'; end if;
end
$technician$;

-- Workshop manager and Admin can see all documents.
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000006',true);
do $manager$
declare v_count integer;
begin
 select count(*) into v_count from public.vehicle_intake_attachments;
 if v_count<>5 then raise exception 'Manager should see all workshop attachments.'; end if;
 select count(*) into v_count from storage.objects s
 join public.vehicle_intake_attachments a on a.storage_path=s.name
 where s.bucket_id='vehicle-intakes';
 if v_count<>5 then raise exception 'Manager should read all registered attachment objects.'; end if;
end
$manager$;
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000001',true);
do $admin$
declare v_count integer;
begin
 select count(*) into v_count from public.vehicle_intake_attachments;
 if v_count<>5 then raise exception 'Admin should see all attachments.'; end if;
 select count(*) into v_count from storage.objects s
 join public.vehicle_intake_attachments a on a.storage_path=s.name
 where s.bucket_id='vehicle-intakes';
 if v_count<>5 then raise exception 'Admin should read all registered attachment objects.'; end if;
end
$admin$;

rollback;
