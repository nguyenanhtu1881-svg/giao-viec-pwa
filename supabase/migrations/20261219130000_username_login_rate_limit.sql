-- Apply a server-side login throttle for username authentication.
-- The table is not readable by browser roles; only the login Edge Function's
-- service-role client can execute the narrowly scoped RPCs.

create table if not exists public.username_login_attempts (
  username text primary key,
  failed_attempts integer not null default 0 check (failed_attempts >= 0),
  window_started_at timestamptz not null default now(),
  blocked_until timestamptz,
  updated_at timestamptz not null default now()
);

alter table public.username_login_attempts enable row level security;
revoke all on table public.username_login_attempts from public, anon, authenticated;
grant all on table public.username_login_attempts to service_role;

create or replace function public.is_username_login_blocked(p_username text)
returns boolean
language sql
security definer
set search_path = ''
as $$
  select coalesce((
    select blocked_until is not null and blocked_until > now()
    from public.username_login_attempts
    where username = lower(btrim(p_username))
  ), false);
$$;

create or replace function public.record_username_login_failure(p_username text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_blocked_until timestamptz;
begin
  insert into public.username_login_attempts(username, failed_attempts, window_started_at, updated_at)
  values (lower(btrim(p_username)), 1, now(), now())
  on conflict (username) do update
  set failed_attempts = case
        when public.username_login_attempts.window_started_at <= now() - interval '15 minutes' then 1
        else public.username_login_attempts.failed_attempts + 1
      end,
      window_started_at = case
        when public.username_login_attempts.window_started_at <= now() - interval '15 minutes' then now()
        else public.username_login_attempts.window_started_at
      end,
      blocked_until = case
        when public.username_login_attempts.window_started_at <= now() - interval '15 minutes' then null
        when public.username_login_attempts.failed_attempts + 1 >= 10 then now() + interval '15 minutes'
        else public.username_login_attempts.blocked_until
      end,
      updated_at = now()
  returning blocked_until into v_blocked_until;

  return v_blocked_until is not null and v_blocked_until > now();
end;
$$;

create or replace function public.clear_username_login_failures(p_username text)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.username_login_attempts
  where username = lower(btrim(p_username));
$$;

revoke all on function public.is_username_login_blocked(text) from public, anon, authenticated;
revoke all on function public.record_username_login_failure(text) from public, anon, authenticated;
revoke all on function public.clear_username_login_failures(text) from public, anon, authenticated;
grant execute on function public.is_username_login_blocked(text) to service_role;
grant execute on function public.record_username_login_failure(text) to service_role;
grant execute on function public.clear_username_login_failures(text) to service_role;
