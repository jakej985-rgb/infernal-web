-- Migration 43: Remove explicit postgres-granted pg_net API access from anon
-- and authenticated roles.
--
-- Scope & Supabase platform limitation (verified on PostgreSQL 17.12 /
-- pg_net 0.20.4):
--   Supabase's extensions.apply_pg_net_grants() gives `postgres` grant option
--   on schema `net` (USAGE) and on `net.http_get`, `net.http_post`, and
--   `net.http_delete` (EXECUTE), and grants those explicitly to `anon`,
--   `authenticated`, and `service_role`.
--
--   Revoking the explicit `postgres`-granted USAGE and EXECUTE privileges from
--   `anon` and `authenticated` below:
--     1. Removes direct role-level grants owned by `postgres`.
--     2. Prevents future `ALTER EXTENSION pg_net UPDATE` runs from re-granting
--        them via extensions.apply_pg_net_grants() ("A role that holds no
--        USAGE gets nothing").
--     3. Preserves `postgres` and `service_role` access so SECURITY DEFINER
--        webhook triggers (`on_client_changes`, `on_appointment_changes`,
--        `on_communication_created`) continue to execute and enqueue normally.
--
--   IMPORTANT: The `PUBLIC` grants on schema `net` (`=U/supabase_admin`),
--   tables `net.http_request_queue` and `net._http_response`
--   (`=arwdm/supabase_admin`), sequence `net.http_request_queue_id_seq`
--   (`=rwU/supabase_admin`), and all 12 `net.*` functions (`=X/supabase_admin`)
--   are owned/granted by `supabase_admin`. The `postgres` role CANNOT revoke
--   them (doing so is a silent no-op / WARNING: no privileges could be
--   revoked). Eliminating effective `PUBLIC` access therefore requires
--   `supabase_admin` (Supabase Support or a future pg_net release) — together
--   with explicit minimal grants to `postgres` so SECURITY DEFINER triggers
--   and the pg_net worker continue to operate.
--
--   In hosted Supabase, direct client exposure is mitigated at the API gateway
--   because schema `net` is NOT listed in PostgREST exposed schemas
--   (`PGRST_DB_SCHEMAS`), `pg_graphql` is not enabled, and no `public` RPC
--   exposes `net.*` or arbitrary SQL execution.
--
-- Forward-only and idempotent.

DO $$
DECLARE
  fn_sig text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'net') THEN
    RETURN;
  END IF;

  -- Revoke explicit postgres-granted EXECUTE on pg_net HTTP functions from
  -- client roles (`anon`, `authenticated`). Looked up dynamically by name to
  -- remain compatible across pg_net versions.
  FOR fn_sig IN
    SELECT p.oid::regprocedure::text
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'net'
      AND p.proname IN ('http_get', 'http_post', 'http_delete')
    ORDER BY p.proname, p.oid
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM anon, authenticated', fn_sig);
  END LOOP;

  -- Revoke explicit postgres-granted USAGE on schema `net` from client roles.
  -- Preserves `postgres` (webhook trigger owner) and `service_role`.
  REVOKE USAGE ON SCHEMA net FROM anon, authenticated;
END;
$$;
