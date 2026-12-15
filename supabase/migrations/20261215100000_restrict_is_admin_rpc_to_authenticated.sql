-- The policies that call is_admin() are scoped to authenticated users.
-- Anonymous clients do not need this SECURITY DEFINER RPC.
begin;

revoke all on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

commit;
