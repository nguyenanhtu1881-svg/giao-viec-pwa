-- Persist manager-only technician display nicknames.
-- The real profile full_name remains the canonical name for all other roles.
begin;

create table if not exists public.manager_technician_nicknames (
  manager_id uuid not null references public.profiles(id) on delete cascade,
  technician_id uuid not null references public.profiles(id) on delete cascade,
  nickname text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (manager_id, technician_id),
  constraint manager_technician_nicknames_not_self check (manager_id <> technician_id),
  constraint manager_technician_nicknames_length check (
    char_length(btrim(nickname)) between 1 and 80
  )
);

create index if not exists manager_technician_nicknames_technician_idx
  on public.manager_technician_nicknames (technician_id);

alter table public.manager_technician_nicknames enable row level security;

drop policy if exists "managers read own technician nicknames" on public.manager_technician_nicknames;
create policy "managers read own technician nicknames"
on public.manager_technician_nicknames
for select to authenticated
using (
  manager_id = (select auth.uid())
  and (public.is_admin() or public.is_active_workshop_manager())
);

drop policy if exists "managers insert own technician nicknames" on public.manager_technician_nicknames;
create policy "managers insert own technician nicknames"
on public.manager_technician_nicknames
for insert to authenticated
with check (
  manager_id = (select auth.uid())
  and (public.is_admin() or public.is_active_workshop_manager())
  and exists (
    select 1 from public.profiles p
    where p.id = technician_id
      and p.role = 'employee'
      and p.work_role = 'technician'
      and p.active = true
  )
);

drop policy if exists "managers update own technician nicknames" on public.manager_technician_nicknames;
create policy "managers update own technician nicknames"
on public.manager_technician_nicknames
for update to authenticated
using (
  manager_id = (select auth.uid())
  and (public.is_admin() or public.is_active_workshop_manager())
)
with check (
  manager_id = (select auth.uid())
  and (public.is_admin() or public.is_active_workshop_manager())
  and exists (
    select 1 from public.profiles p
    where p.id = technician_id
      and p.role = 'employee'
      and p.work_role = 'technician'
      and p.active = true
  )
);

drop policy if exists "managers delete own technician nicknames" on public.manager_technician_nicknames;
create policy "managers delete own technician nicknames"
on public.manager_technician_nicknames
for delete to authenticated
using (
  manager_id = (select auth.uid())
  and (public.is_admin() or public.is_active_workshop_manager())
);

revoke all on public.manager_technician_nicknames from anon, public;
grant select, insert, update, delete on public.manager_technician_nicknames to authenticated;

create or replace function public.set_manager_technician_nickname_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  new.nickname := btrim(new.nickname);
  new.updated_at := now();
  return new;
end;
$function$;

revoke all on function public.set_manager_technician_nickname_updated_at() from public, anon, authenticated;

drop trigger if exists manager_technician_nicknames_set_updated_at
  on public.manager_technician_nicknames;
create trigger manager_technician_nicknames_set_updated_at
before insert or update on public.manager_technician_nicknames
for each row execute function public.set_manager_technician_nickname_updated_at();

comment on table public.manager_technician_nicknames is
  'Per-manager persistent technician nicknames. Never replaces profiles.full_name.';
commit;
