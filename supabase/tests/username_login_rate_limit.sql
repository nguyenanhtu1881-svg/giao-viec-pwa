-- Verify username login throttling is atomic, private, and reset on success.
begin;

do $$
declare
  i integer;
  v_blocked boolean;
begin
  perform public.clear_username_login_failures('ratelimit_test');
  if public.is_username_login_blocked('ratelimit_test') then
    raise exception 'A new username must not be blocked.';
  end if;

  for i in 1..9 loop
    v_blocked := public.record_username_login_failure('ratelimit_test');
    if v_blocked then
      raise exception 'Username was blocked before the tenth failed attempt.';
    end if;
  end loop;

  v_blocked := public.record_username_login_failure('ratelimit_test');
  if not v_blocked or not public.is_username_login_blocked('ratelimit_test') then
    raise exception 'The tenth failed attempt must start a 15-minute block.';
  end if;

  perform public.clear_username_login_failures('ratelimit_test');
  if public.is_username_login_blocked('ratelimit_test') then
    raise exception 'Successful authentication must be able to clear the failure counter.';
  end if;
end
$$;

do $$
begin
  if has_table_privilege('anon','public.username_login_attempts','select')
     or has_table_privilege('authenticated','public.username_login_attempts','select') then
    raise exception 'Browser roles must not read login attempt counters.';
  end if;
  if has_function_privilege('anon','public.record_username_login_failure(text)','execute')
     or has_function_privilege('authenticated','public.record_username_login_failure(text)','execute') then
    raise exception 'Browser roles must not execute login throttle mutation RPCs.';
  end if;
end
$$;

rollback;
