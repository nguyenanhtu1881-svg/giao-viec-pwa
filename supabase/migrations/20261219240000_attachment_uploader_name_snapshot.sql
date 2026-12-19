-- Preserve the uploader's display name as an immutable snapshot on each vehicle attachment.
begin;

alter table public.vehicle_intake_attachments
  add column uploaded_by_name text not null default 'Nhân viên';

update public.vehicle_intake_attachments a
set uploaded_by_name = coalesce(nullif(btrim(p.full_name), ''), 'Nhân viên')
from public.profiles p
where p.id = a.uploaded_by;

create or replace function public.set_vehicle_intake_attachment_uploader_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  select coalesce(nullif(btrim(p.full_name), ''), 'Nhân viên')
    into new.uploaded_by_name
  from public.profiles p
  where p.id = new.uploaded_by;

  if new.uploaded_by_name is null then
    raise exception 'Không xác định được người tải ảnh hồ sơ xe.';
  end if;

  return new;
end;
$function$;

revoke all on function public.set_vehicle_intake_attachment_uploader_name() from public, anon, authenticated;

create trigger set_vehicle_intake_attachment_uploader_name_trigger
before insert on public.vehicle_intake_attachments
for each row execute function public.set_vehicle_intake_attachment_uploader_name();

commit;
