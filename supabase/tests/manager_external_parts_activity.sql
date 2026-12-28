-- Manager-only access to auditable external-parts order and purchase events.
begin;
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data) values
 ('96000000-0000-0000-0000-000000000001','authenticated','authenticated','manager-parts-audit@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000002','authenticated','authenticated','clerk-parts-audit@example.invalid','',now(),'{}','{}'),
 ('96000000-0000-0000-0000-000000000003','authenticated','authenticated','advisor-parts-audit@example.invalid','',now(),'{}','{}');
insert into public.profiles(id,full_name,email,role,active,work_role) values
 ('96000000-0000-0000-0000-000000000001','Manager Parts Audit','manager-parts-audit@example.invalid','employee',true,'manager'),
 ('96000000-0000-0000-0000-000000000002','Parts Clerk Audit','clerk-parts-audit@example.invalid','employee',true,'parts_clerk'),
 ('96000000-0000-0000-0000-000000000003','Advisor Parts Audit','advisor-parts-audit@example.invalid','employee',true,'intake')
on conflict(id) do update set role=excluded.role,active=excluded.active,work_role=excluded.work_role;
insert into public.vehicle_intakes(id,plate_number,image_path,station_no,received_by,received_at)
values('96000000-0000-0000-0000-000000000010','50H-96010','96000000-0000-0000-0000-000000000003/audit.jpg',1,'96000000-0000-0000-0000-000000000003',now());
insert into public.vehicle_intake_external_part_orders(vehicle_intake_id,part_name,is_ordered,order_price,ordered_at,ordered_by,advisor_ordered_at,advisor_ordered_by)
values('96000000-0000-0000-0000-000000000010','Lọc dầu',true,125000,now()-interval '2 hours','96000000-0000-0000-0000-000000000002',now()-interval '1 hour','96000000-0000-0000-0000-000000000003');
insert into public.vehicle_intake_external_part_order_events(vehicle_intake_id,part_name,action,order_price,actor_id,created_at)
values('96000000-0000-0000-0000-000000000010','Lọc dầu','ordered',125000,'96000000-0000-0000-0000-000000000002',now()-interval '2 hours'),
      ('96000000-0000-0000-0000-000000000010','Lọc dầu','advisor_ordered',125000,'96000000-0000-0000-0000-000000000003',now()-interval '1 hour');
insert into public.vehicle_intake_external_part_events(vehicle_intake_id,part_name,action,actor_id,created_at)
values('96000000-0000-0000-0000-000000000010','Lọc dầu','purchased','96000000-0000-0000-0000-000000000002',now());
set local role authenticated;
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000001',true);
do $manager_can_read$
declare v_count integer; v_order integer; v_confirm integer; v_purchase integer;
begin
 select count(*),count(*) filter(where action='ordered'),count(*) filter(where action='advisor_ordered'),count(*) filter(where action='purchased')
 into v_count,v_order,v_confirm,v_purchase
 from public.get_manager_external_part_activity()
 where vehicle_intake_id='96000000-0000-0000-0000-000000000010';
 if v_count<>3 or v_order<>1 or v_confirm<>1 or v_purchase<>1 then
   raise exception 'Manager must see order, advisor confirmation and purchase audit events; got %, %, %, %.',v_count,v_order,v_confirm,v_purchase;
 end if;
end
$manager_can_read$;
select set_config('request.jwt.claim.sub','96000000-0000-0000-0000-000000000002',true);
do $parts_clerk_denied$
declare v_denied boolean:=false;
begin
 begin perform * from public.get_manager_external_part_activity();
 exception when others then v_denied:=true; end;
 if not v_denied then raise exception 'Parts clerk must not call manager-only workshop audit RPC.'; end if;
end
$parts_clerk_denied$;
do $anonymous_denied$
begin
 if has_function_privilege('anon','public.get_manager_external_part_activity()','EXECUTE') then
   raise exception 'Anonymous users must not execute manager parts audit RPC.';
 end if;
end
$anonymous_denied$;
rollback;
