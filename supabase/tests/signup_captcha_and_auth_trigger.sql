do $$
declare
  v_rls boolean;
begin
  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='signup_captcha_challenges';
  if v_rls is distinct from true then
    raise exception 'Signup CAPTCHA challenge table must have RLS enabled.';
  end if;
  if has_table_privilege('anon','public.signup_captcha_challenges','select')
     or has_table_privilege('authenticated','public.signup_captcha_challenges','select') then
    raise exception 'Browser roles must not read CAPTCHA challenges.';
  end if;
  if not exists (
    select 1 from pg_trigger t
    join pg_proc p on p.oid=t.tgfoid
    where t.tgrelid='auth.users'::regclass and not t.tgisinternal
      and p.pronamespace='public'::regnamespace and p.proname='handle_new_user'
  ) then
    raise exception 'Auth user creation must create the pending employee profile.';
  end if;
end
$$;
