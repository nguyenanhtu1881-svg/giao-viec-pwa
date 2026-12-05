create table if not exists public.push_subscriptions (
  endpoint text primary key,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  subscription jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.push_subscriptions enable row level security;
drop policy if exists "users manage own push subscriptions" on public.push_subscriptions;
create policy "users manage own push subscriptions"
on public.push_subscriptions for all to authenticated
using (profile_id = (select auth.uid()))
with check (profile_id = (select auth.uid()));

create or replace function public.get_web_push_vapid_config()
returns jsonb language sql security definer set search_path=public,vault
as $$
  select jsonb_build_object(
    'public_key', (select decrypted_secret from vault.decrypted_secrets where name='web_push_public_key'),
    'private_key', (select decrypted_secret from vault.decrypted_secrets where name='web_push_private_key')
  );
$$;
revoke all on function public.get_web_push_vapid_config() from public,anon,authenticated;
grant execute on function public.get_web_push_vapid_config() to service_role;

create or replace function public.store_web_push_vapid_config(p_public_key text,p_private_key text)
returns jsonb language plpgsql security definer set search_path=public,vault
as $$
declare current_public text; current_private text;
begin
  perform pg_advisory_xact_lock(hashtext('web_push_vapid_config'));
  select decrypted_secret into current_public from vault.decrypted_secrets where name='web_push_public_key';
  select decrypted_secret into current_private from vault.decrypted_secrets where name='web_push_private_key';
  if current_public is null and current_private is null then
    perform vault.create_secret(p_public_key,'web_push_public_key','Public VAPID key for Giao Viet notifications');
    perform vault.create_secret(p_private_key,'web_push_private_key','Private VAPID key for Giao Viet notifications');
    current_public := p_public_key;
    current_private := p_private_key;
  end if;
  if current_public is null or current_private is null then
    raise exception 'Web Push key configuration is incomplete.';
  end if;
  return jsonb_build_object('public_key',current_public,'private_key',current_private);
end;
$$;
revoke all on function public.store_web_push_vapid_config(text,text) from public,anon,authenticated;
grant execute on function public.store_web_push_vapid_config(text,text) to service_role;
