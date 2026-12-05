create table if not exists public.staff_position_slots (
  slot_key text primary key,
  slot_label text not null unique,
  account_role text not null check (account_role in ('admin','employee')),
  work_role text not null check (work_role in ('manager','intake','unassigned')),
  sort_order smallint not null unique,
  profile_id uuid unique references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.staff_position_slots enable row level security;
drop policy if exists "admins manage staff position slots" on public.staff_position_slots;
create policy "admins manage staff position slots"
on public.staff_position_slots for all to authenticated
using (public.is_admin())
with check (public.is_admin());

insert into public.staff_position_slots(slot_key,slot_label,account_role,work_role,sort_order)
values
 ('manager_1','QL 1','admin','manager',1),
 ('advisor_1','Cvdv 1','employee','intake',2),
 ('employee_1','NV1','employee','unassigned',3),
 ('employee_2','NV2','employee','unassigned',4),
 ('employee_3','NV3','employee','unassigned',5)
on conflict (slot_key) do nothing;
