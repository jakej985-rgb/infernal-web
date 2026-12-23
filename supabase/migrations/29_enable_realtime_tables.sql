-- Enable Supabase Realtime for every table the app consumes via `.stream()`.
-- Without publication membership, subscriptions fail with
-- RealtimeSubscribeException(channelError). Idempotent.
do $$
declare
  t text;
begin
  foreach t in array array[
    'quotes', 'appointments', 'clients', 'integration_settings', 'users',
    'settings', 'communications', 'inventory', 'documents', 'organizations',
    'requests'
  ] loop
    if to_regclass('public.' || t) is not null
       and not exists (
         select 1 from pg_publication_tables
         where pubname = 'supabase_realtime'
           and schemaname = 'public' and tablename = t
       ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
