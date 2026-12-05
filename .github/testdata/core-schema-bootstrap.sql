-- TEST-ONLY FIXTURE.
-- This is not a historical migration and must never be applied to Production.
-- It provides the core objects that existed before the tracked migration history.
-- Table columns, constraints, and is_admin() were inspected from Production catalogs.
-- work_role and the pending-activation behavior are intentionally left to tracked migrations.
-- The pre-history default for profiles.active is unknown, so this fixture leaves it unset;
-- migration 20261103071430 sets the final default to false.
-- No Production data, secrets, or account rows are included.

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  email text,
  role text not null default 'employee'
    check (role in ('admin', 'employee')),
  active boolean not null,
  created_at timestamptz not null default now()
);

create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null
    check (char_length(title) >= 1 and char_length(title) <= 140),
  notes text,
  status text not null default 'todo'
    check (status in ('todo', 'doing', 'paused', 'done')),
  priority text not null default 'normal'
    check (priority in ('normal', 'high')),
  due_at timestamptz not null,
  assignee_id uuid not null references public.profiles(id),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  pause_reason text
);

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and role = 'admin'
      and active = true
  );
$$;

alter table public.profiles enable row level security;
alter table public.tasks enable row level security;

create policy "profiles read own or admin"
  on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());

create policy "admin can update profiles"
  on public.profiles for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

create policy "admin sees all tasks employee sees assigned"
  on public.tasks for select to authenticated
  using (public.is_admin() or assignee_id = auth.uid());

create policy "admin inserts tasks"
  on public.tasks for insert to authenticated
  with check (public.is_admin() and created_by = auth.uid());

create policy "admin updates tasks"
  on public.tasks for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

grant select, update on public.profiles to authenticated;
grant select, insert, update on public.tasks to authenticated;
