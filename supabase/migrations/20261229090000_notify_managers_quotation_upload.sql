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

