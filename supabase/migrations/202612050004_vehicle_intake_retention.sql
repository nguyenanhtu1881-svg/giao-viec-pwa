create extension if not exists pg_cron;
create extension if not exists pg_net;

do $$
begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'vehicle_intake_cleanup_token') then
    perform vault.create_secret(encode(gen_random_bytes(32), 'hex'), 'vehicle_intake_cleanup_token', 'Authorization token for the 45-day vehicle intake cleanup job');
  end if;
end
$$;

create or replace function public.verify_vehicle_cleanup_token(p_token text)
returns boolean
language sql
security definer
set search_path = public, vault
as $$
  select exists (
    select 1 from vault.decrypted_secrets
    where name = 'vehicle_intake_cleanup_token'
      and decrypted_secret = p_token
  );
$$;
revoke all on function public.verify_vehicle_cleanup_token(text) from public, anon, authenticated;
grant execute on function public.verify_vehicle_cleanup_token(text) to service_role;

select cron.schedule(
  'vehicle-intakes-retention',
  '30 19 * * *',
  $job$
    select net.http_post(
      url := 'https://xpxmxszuoiagvbmpuboc.supabase.co/functions/v1/cleanup-vehicle-intakes',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'apikey', 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InhweG14c3p1b2lhZ3ZibXB1b2MiLCJyb2xlIjoiYW5vbiIsImlhdCI6MTc5MTg0NjQ1NywiZXhwIjoyMTA3NDIyNDU3fQ.GcH5I89eP1SjPDwolDymd45I7qdPe1k2tyOzFtzA1YA',
        'x-intake-cleanup-token', (select decrypted_secret from vault.decrypted_secrets where name = 'vehicle_intake_cleanup_token')
      ),
      body := '{}'::jsonb,
      timeout_milliseconds := 120000
    );
  $job$
);
