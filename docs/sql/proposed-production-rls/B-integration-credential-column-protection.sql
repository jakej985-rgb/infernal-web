-- ============================================================================
-- Package B: Integration Credential Column Protection (smtp_password)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- FINDING (verified in B2.21C):
--   * Production public.integration_settings contains column smtp_password (text).
--   * anon and authenticated currently hold INSERT, REFERENCES, SELECT, UPDATE on it.
--   * origin/main disconnect-integration/index.ts:74 STILL writes
--     `smtp_password: null` to `public.integration_settings` via service_role.
--     (Correction to B2.21C summary: origin/main save-smtp-config/index.ts:71-76
--     writes `smtp_password` to `public.integration_secrets`, NOT
--     `public.integration_settings`, though it lacked caller-role checks.)
--   * origin/nightly Edge Functions exclusively use public.integration_secrets
--     (via set_shop_smtp_integration RPC / service_role) and never read or write
--     integration_settings.smtp_password.
--   * Flutter integration_service.dart (B2.21D fix/b2-rls-compatibility) now
--     requests ONLY the 10 non-secret columns explicitly (no SELECT *), and
--     NEVER reads or deserializes smtp_password.
--
-- STRATEGY:
--   * DO NOT DROP smtp_password yet (would break deployed origin/main
--     disconnect-integration Edge Function).
--   * Replace table-level SELECT on integration_settings with explicit column-level
--     SELECT omitting smtp_password for authenticated (zero impact on service_role).
--   * Drop the column ONLY in a separate future migration AFTER confirming
--     deployed disconnect-integration matches origin/nightly.
--
-- PRECONDITIONS:
--   1. Execute after Package A (or stand-alone if urgent).
--   2. Deploy the B2.21D integration_service.dart explicit-projection fix
--      (via nightly -> rc -> main) BEFORE executing Package B on production!
--
-- CRITICAL COMPATIBILITY WARNING:
--   * Legacy origin/main and pre-B2.21D nightly integration_service.dart used
--     `.stream(primaryKey: ['org_id'])`, which hardcodes `SELECT *` in
--     supabase-2.13.0/lib/src/supabase_stream_builder.dart:250 and returns
--     HTTP 403 / 42501 when column-level SELECT on smtp_password is revoked!
--   * Deploy B2.21D's explicit-projection integration_service.dart FIRST (or
--     drop smtp_password after promoting nightly Edge Functions to production).
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'integration_settings'
      AND column_name = 'smtp_password'
  ) THEN
    RAISE EXCEPTION 'Package B aborted: integration_settings.smtp_password does not exist.';
  END IF;
END;
$$;

-- Remove table-level privileges from PUBLIC, anon, authenticated (including smtp_password).
REVOKE ALL ON TABLE public.integration_settings FROM PUBLIC, anon, authenticated;
REVOKE ALL (smtp_password) ON TABLE public.integration_settings FROM PUBLIC, anon, authenticated;

-- Grant authenticated SELECT ONLY on the 10 non-secret columns.
-- (Verify Flutter integration_service.dart compatibility first — see warning above!)
GRANT SELECT (
  org_id,
  type,
  google_connected,
  google_email,
  google_scopes,
  smtp_connected,
  smtp_host,
  smtp_port,
  smtp_user,
  updated_at
) ON TABLE public.integration_settings TO authenticated;

-- Keep service_role full access so deployed origin/main save-smtp-config and
-- disconnect-integration continue operating without breakage.
GRANT ALL ON TABLE public.integration_settings TO service_role;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION QUERIES (read-only)
-- ============================================================================
/*
SELECT grantee, column_name, string_agg(privilege_type, ',' ORDER BY privilege_type) AS privs
FROM information_schema.column_privileges
WHERE table_schema = 'public'
  AND table_name = 'integration_settings'
  AND column_name = 'smtp_password'
GROUP BY 1, 2
ORDER BY 1;
-- Expected: ONLY postgres and service_role. ZERO rows for PUBLIC, anon, authenticated.
*/

-- ============================================================================
-- FAILURE CONDITIONS
-- ============================================================================
-- * Flutter watchConfig() using .stream(primaryKey: ['org_id']) throws 42501
--   on initial SELECT * -> requires updating integration_service.dart to explicit
--   non-secret column list OR executing the column drop migration after nightly
--   Edge Functions are deployed to production!
--
-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: Do NOT re-grant smtp_password to PUBLIC or anon, and avoid
-- re-granting SELECT on smtp_password to authenticated (would expose legacy
-- encrypted SMTP credentials). If watchConfig() breaks unexpectedly during
-- rollout, prefer deploying the explicit-column fix or dropping the unused
-- column after migrating Edge Functions to integration_secrets.
--
-- Future optional step (ONLY AFTER nightly Edge Functions are live on prod):
/*
-- PROPOSED ONLY — NOT EXECUTED (IRREVERSIBLE — verify no legacy ciphertext needed first!)
-- ALTER TABLE public.integration_settings DROP COLUMN smtp_password;
*/
