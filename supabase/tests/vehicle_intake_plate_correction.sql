-- Plate corrections require explicit owner-advisor confirmation and keep an audit trail.
begin;

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data) values
 ('97000000-0000-0000-0000-000000000001','authenticated','authenticated','plate-advisor@example.invalid','',now(),'{}','{}'),
 ('97000000-0000-0000-0000-000000000002','authenticated','authenticated','plate-other@example.invalid','',now(),'{}','{}'),
 ('97000000-0000-0000-0000-000000000003','authenticated','authenticated','plate-tech@example.invalid','',now(),'{}','{}');

insert into public.profiles(id,full_name,email,role,active,work_role) values
 ('97000000-0000-0000-0000-000000000001','Plate Advisor','plate-advisor@example.invalid','employee',true,'intake'),
 ('97000000-0000-0000-0000-000000000002','Other Advisor','plate-other@example.invalid','employee',true,'intake'),
 ('97000000-0000-0000-0000-000000000003','Plate Technician','plate-tech@example.invalid','employee',true,'technician')
on conflict(id) do update set full_name=excluded.full_name,email=excluded.email,role=excluded.role,active=excluded.active,work_role=excluded.work_role;

insert into public.vehicle_intakes(id,plate_number,image_path,station_no,received_by,received_at)
values
 ('97000000-0000-0000-0000-000000000010','51H-12345','plate-test/vehicle.jpg',1,'97000000-0000-0000-0000-000000000001',now()),
 ('97000000-0000-0000-0000-000000000011','51H-54321','plate-test/other.jpg',1,'97000000-0000-0000-0000-000000000002',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','97000000-0000-0000-0000-000000000001',true);

do $owner_correction$
declare v_version timestamptz; v_plate text; v_events integer;
begin
 select updated_at into v_version from public.vehicle_intakes
 where id='97000000-0000-0000-0000-000000000010';
 perform public.confirm_vehicle_intake_plate(
  '97000000-0000-0000-0000-000000000010',v_version,'51H 67890'
 );
 select plate_number into v_plate from public.vehicle_intakes
 where id='97000000-0000-0000-0000-000000000010';
 select count(*) into v_events from public.vehicle_intake_plate_changes
 where vehicle_intake_id='97000000-0000-0000-0000-000000000010'
   and old_plate_number='51H-12345' and new_plate_number='51H-67890'
   and changed_by='97000000-0000-0000-0000-000000000001'
   and changed_by_name='Plate Advisor';
 if v_plate<>'51H-67890' or v_events<>1 then
  raise exception 'Plate correction or its audit record was not saved.';
 end if;
end
$owner_correction$;

-- A stale optimistic-concurrency token must not overwrite the newer plate.
do $stale_version$
declare v_denied boolean:=false;
begin
 begin
  perform public.confirm_vehicle_intake_plate(
   '97000000-0000-0000-0000-000000000010',
   (select received_at from public.vehicle_intakes where id='97000000-0000-0000-0000-000000000010'),
   '51H 11111'
  );
 exception when others then v_denied:=true;
 end;
 if not v_denied then raise exception 'Stale plate correction unexpectedly succeeded.'; end if;
end
$stale_version$;

-- An advisor cannot correct a vehicle owned by another advisor.
select set_config('request.jwt.claim.sub','97000000-0000-0000-0000-000000000002',true);
do $foreign_vehicle$
declare v_denied boolean:=false;
begin
 begin
  perform public.confirm_vehicle_intake_plate(
   '97000000-0000-0000-0000-000000000010',
   (select updated_at from public.vehicle_intakes where id='97000000-0000-0000-0000-000000000010'),
   '51H 22222'
  );
 exception when others then v_denied:=true;
 end;
 if not v_denied then raise exception 'Unrelated advisor unexpectedly corrected another advisor vehicle.'; end if;
end
$foreign_vehicle$;

-- Technician cannot read correction history or execute the correction RPC.
select set_config('request.jwt.claim.sub','97000000-0000-0000-0000-000000000003',true);
do $technician_denied$
declare v_count integer; v_denied boolean:=false;
begin
 select count(*) into v_count from public.vehicle_intake_plate_changes;
 if v_count<>0 then raise exception 'Technician unexpectedly read plate correction history.'; end if;
 begin
  perform public.confirm_vehicle_intake_plate(
   '97000000-0000-0000-0000-000000000010',
   (select updated_at from public.vehicle_intakes where id='97000000-0000-0000-0000-000000000010'),
   '51H 33333'
  );
 exception when others then v_denied:=true;
 end;
 if not v_denied then raise exception 'Technician unexpectedly executed plate correction RPC.'; end if;
end
$technician_denied$;

reset role;
rollback;
