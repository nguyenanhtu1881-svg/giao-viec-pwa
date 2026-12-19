-- Add a unique, case-insensitive username while retaining email internally for Supabase Auth.
alter table public.profiles add column if not exists username text;

with normalized as (
  select id,
    lower(regexp_replace(split_part(coalesce(email,''),'@',1),'[^a-zA-Z0-9._-]','','g')) as base_name
  from public.profiles
), ranked as (
  select id, base_name, row_number() over(partition by base_name order by id) as duplicate_no
  from normalized
)
update public.profiles p
set username = case
  when length(r.base_name) >= 3 and r.duplicate_no = 1 then left(r.base_name,32)
  else left(coalesce(nullif(r.base_name,''),'user'),24) || '_' || left(replace(r.id::text,'-',''),6)
end
from ranked r
where p.id = r.id and (p.username is null or btrim(p.username) = '');

alter table public.profiles
  add constraint profiles_username_format_check
  check (username is null or username ~ '^[a-z0-9][a-z0-9._-]{2,31}$');

create unique index if not exists profiles_username_lower_unique
  on public.profiles (lower(username))
  where username is not null;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_requested_work_role text := coalesce(new.raw_user_meta_data->>'requested_work_role', 'unassigned');
  v_username text := lower(btrim(coalesce(new.raw_user_meta_data->>'username','')));
begin
  -- Keep compatibility with trusted/legacy Auth user creation paths that do not
  -- send signup metadata. Public signup still supplies an explicit username.
  if v_username = '' then
    v_username := lower(regexp_replace(split_part(coalesce(new.email,''),'@',1),'[^a-zA-Z0-9._-]','','g'));
    if length(v_username) < 3 then
      v_username := 'user_' || left(replace(new.id::text,'-',''),6);
    end if;
    v_username := left(v_username,32);
  end if;
  if v_requested_work_role not in ('intake','technician','parts_clerk','manager') then
    v_requested_work_role := 'unassigned';
  end if;

  if v_username !~ '^[a-z0-9][a-z0-9._-]{2,31}$' then
    raise exception 'Tên tài khoản không hợp lệ.';
  end if;

  insert into public.profiles(id, full_name, email, username, role, active, work_role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name',''),
    new.email,
    v_username,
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
