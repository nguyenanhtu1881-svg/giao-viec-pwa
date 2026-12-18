-- Persist the position selected during signup for manager review.
-- The requested position is not an authorization grant: new profiles stay inactive
-- and receive the ordinary employee account role until an Admin approves them.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_requested_work_role text := coalesce(new.raw_user_meta_data->>'requested_work_role', 'unassigned');
begin
  if v_requested_work_role not in ('intake','technician','parts_clerk','manager') then
    v_requested_work_role := 'unassigned';
  end if;

  insert into public.profiles(id, full_name, email, role, active, work_role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name',''),
    new.email,
    'employee',
    false,
    v_requested_work_role
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

grant execute on function public.handle_new_user() to supabase_auth_admin;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
