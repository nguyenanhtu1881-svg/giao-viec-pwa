-- Public signup uses a short-lived server-verified image challenge.
-- The challenge table is service-role only; browser clients never read answers.
create table if not exists public.signup_captcha_challenges (
  id uuid primary key,
  answer_hash text not null,
  expires_at timestamptz not null,
  attempts smallint not null default 0 check (attempts between 0 and 5),
  consumed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists signup_captcha_challenges_expiry_idx
  on public.signup_captcha_challenges (expires_at);

alter table public.signup_captcha_challenges enable row level security;
revoke all on public.signup_captcha_challenges from public, anon, authenticated;
grant select, insert, update, delete on public.signup_captcha_challenges to service_role;

-- Ensure Auth-created users get their pending employee profile in every
-- environment, including newly provisioned Staging projects.
do $$
begin
  if not exists (
    select 1
    from pg_trigger t
    join pg_proc p on p.oid = t.tgfoid
    where t.tgrelid = 'auth.users'::regclass
      and not t.tgisinternal
      and p.pronamespace = 'public'::regnamespace
      and p.proname = 'handle_new_user'
  ) then
    create trigger on_auth_user_created
      after insert on auth.users
      for each row execute function public.handle_new_user();
  end if;
end
$$;
