-- Existing deployments already have attachments; clean CI rebuild defers them.
do $migration$
begin
 if to_regclass('public.vehicle_intake_attachments') is not null then
 execute $constraints$alter table public.profile_notifications drop constraint if exists profile_notifications_notification_type_check;
alter table public.profile_notifications add constraint profile_notifications_notification_type_check check (notification_type in ('quotation_missing','external_part_order_pending','quotation_updated'));
$constraints$;
 execute $definition$create or replace function public.notify_managers_quotation_upload()
returns trigger language plpgsql security definer set search_path = '' as $body$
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
$body$;
revoke all on function public.notify_managers_quotation_upload() from public,anon,authenticated;
drop trigger if exists notify_managers_quotation_upload on public.vehicle_intake_attachments;
create trigger notify_managers_quotation_upload after insert on public.vehicle_intake_attachments
for each row execute function public.notify_managers_quotation_upload();
$definition$;
 end if;
end;
$migration$;
