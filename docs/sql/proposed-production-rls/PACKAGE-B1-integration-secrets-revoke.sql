-- ============================================================================
-- Package B1: Revoke Excess Client Grants on public.integration_secrets
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED (SEPARATE AUTHORIZATION REQUIRED)
-- Decision:  APPROVED DESIGN (B2.23 #5) — execution NOT yet authorized
-- ============================================================================
-- Defense-in-depth: public.integration_secrets already has RLS=true and a
-- `Block all client access` policy (qual=false), but anon and authenticated
-- still hold table-level arwdDxtm grants on production. Only service_role
-- Edge Functions access integration_secrets.
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.integration_secrets') IS NULL THEN
    RAISE EXCEPTION 'Package B1 aborted: public.integration_secrets does not exist.';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.integration_secrets'::regclass) THEN
    RAISE EXCEPTION 'Package B1 aborted: RLS is unexpectedly disabled on public.integration_secrets.';
  END IF;
END;
$$;

REVOKE ALL ON TABLE public.integration_secrets FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.integration_secrets TO service_role;

COMMIT;
