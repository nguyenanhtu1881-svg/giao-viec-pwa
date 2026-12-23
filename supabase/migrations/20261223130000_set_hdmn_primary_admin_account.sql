-- Set the long-term HDMN primary administrator account.
-- This updates only database authorization rules; it does not activate or
-- modify any employee profile.
create or replace function public.is_primary_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and lower(email) = 'nguyenanhtu1881@gmail.com'
      and role = 'admin'
      and active = true
  );
$$;

revoke execute on function public.is_primary_admin() from public, anon;
grant execute on function public.is_primary_admin() to authenticated;

drop policy if exists "admin can update profiles" on public.profiles;
drop policy if exists "primary admin can update profiles" on public.profiles;
create policy "primary admin can update profiles"
on public.profiles
for update
to authenticated
using (public.is_primary_admin())
with check (public.is_primary_admin());

drop policy if exists "admins manage intake station users" on public.intake_station_users;
drop policy if exists "primary admin manages intake station users" on public.intake_station_users;
create policy "primary admin manages intake station users"
on public.intake_station_users
for all
to authenticated
using (public.is_primary_admin())
with check (public.is_primary_admin());

-- Prevent accidental demotion or deactivation of the designated account.
create or replace function public.protect_primary_admin()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if lower(old.email) = 'nguyenanhtu1881@gmail.com'
     and (new.role <> 'admin' or new.active = false) then
    raise exception 'Không thể hạ quyền hoặc khóa tài khoản Admin chính.';
  end if;
  return new;
end;
$$;

drop trigger if exists protect_primary_admin_trigger on public.profiles;
create trigger protect_primary_admin_trigger
before update on public.profiles
for each row execute function public.protect_primary_admin();
