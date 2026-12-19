-- Persist quotation-missing alerts for the exact advisor who owns the intake.
begin;

create table public.profile_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  vehicle_intake_id uuid not null references public.vehicle_intakes(id) on delete cascade,
  notification_type text not null check (notification_type in ('quotation_missing')),
  vehicle_plate text not null,
  title text not null,
  body text not null,
  created_at timestamptz not null default now(),
  read_at timestamptz
);

create index profile_notifications_recipient_created_idx
  on public.profile_notifications(recipient_id, created_at desc, id desc);
create index profile_notifications_unread_idx
  on public.profile_notifications(recipient_id, created_at desc)
  where read_at is null;

alter table public.profile_notifications enable row level security;

create policy "users read their own notifications"
on public.profile_notifications for select to authenticated
using (recipient_id = (select auth.uid()));

create policy "users mark their own notifications read"
on public.profile_notifications for update to authenticated
using (recipient_id = (select auth.uid()))
with check (recipient_id = (select auth.uid()));

revoke all on public.profile_notifications from public, anon, authenticated;
grant select on public.profile_notifications to authenticated;
grant update(read_at) on public.profile_notifications to authenticated;

create or replace function public.create_quotation_missing_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_recipient uuid;
  v_plate text;
begin
  if new.quotation_status <> 'missing'
     or (tg_op = 'UPDATE' and old.quotation_status is not distinct from 'missing') then
    return new;
  end if;

  select i.received_by, coalesce(nullif(btrim(i.plate_number), ''), 'Chưa có biển số')
    into v_recipient, v_plate
  from public.vehicle_intakes i
  where i.id = new.vehicle_intake_id;

  if v_recipient is not null then
    insert into public.profile_notifications(
      recipient_id, vehicle_intake_id, notification_type, vehicle_plate, title, body
    ) values (
      v_recipient,
      new.vehicle_intake_id,
      'quotation_missing',
      v_plate,
      'Xe chưa có báo giá',
      'Xe ' || v_plate || ' đang được đánh dấu chưa có báo giá. Vui lòng kiểm tra và bổ sung báo giá.'
    );
  end if;
  return new;
end;
$function$;

revoke all on function public.create_quotation_missing_notification() from public, anon, authenticated;

create trigger create_quotation_missing_notification
after insert or update of quotation_status
on public.vehicle_intake_warehouse_status
for each row
execute function public.create_quotation_missing_notification();

do $publication$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'profile_notifications'
     ) then
    alter publication supabase_realtime add table public.profile_notifications;
  end if;
end
$publication$;

commit;
