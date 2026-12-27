-- ============================================================================
-- Package A: Seven-Table Anonymous and Excess Privilege Containment
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- IMPORTANT CLASSIFICATION:
--   * Removes PUBLIC/anon table & column privileges completely.
--   * Removes DELETE, TRUNCATE, REFERENCES, TRIGGER from authenticated.
--   * Preserves service_role (all 7 privileges) and postgres trigger execution.
--   * DOES NOT enforce authenticated cross-tenant isolation while RLS is OFF.
--     Packages C + D1..D7 are mandatory for full tenant containment.
--
-- PRECONDITIONS:
--   1. Explicit operator authorization for Package A on nmrnbwnyivxktbjukspu.
--   2. Pre-change snapshot of table_privileges and column_privileges saved.
--   3. Confirm no production client relies on anon access or hard DELETE on any
--      of these 7 tables (verified against origin/main and origin/nightly: none).
--
-- APPLICATION COMPATIBILITY DEPENDENCIES:
--   * Safe to execute BEFORE nightly -> rc -> main promotion.
--   * Existing origin/main authenticated reads/writes/soft-deletes continue
--     because SELECT, INSERT, UPDATE remain granted to authenticated.
--   * Exception: integration_settings writes belong to service_role Edge
--     Functions only; see Package D5 to tighten authenticated to SELECT-only
--     after verifying no legacy client writes integration_settings directly.
--   * Note: Trigger functions (on_appointment_changes, on_client_changes,
--     on_communication_created) are owned by postgres and remain active on
--     authenticated INSERT/UPDATE.
-- ============================================================================

BEGIN;

-- Read-only metadata assertions (zero business rows read).
DO $$
DECLARE
  missing_tables text[];
BEGIN
  SELECT array_agg(t) INTO missing_tables
  FROM unnest(ARRAY[
    'inventory', 'quotes', 'clients', 'appointments',
    'integration_settings', 'documents', 'communications'
  ]) AS t
  WHERE to_regclass('public.' || t) IS NULL;

  IF missing_tables IS NOT NULL THEN
    RAISE EXCEPTION 'Package A aborted: missing table(s): %', missing_tables;
  END IF;
END;
$$;

-- Strip all privileges from PUBLIC, anon, and authenticated (table + column grants).
REVOKE ALL ON TABLE
  public.inventory,
  public.quotes,
  public.clients,
  public.appointments,
  public.integration_settings,
  public.documents,
  public.communications
FROM PUBLIC, anon, authenticated;

-- Restore strictly minimum DML needed by current origin/main + origin/nightly apps
-- (soft-deletes use UPDATE; zero hard DELETE/TRUNCATE/REFERENCES/TRIGGER).
GRANT SELECT, INSERT, UPDATE ON TABLE
  public.inventory,
  public.quotes,
  public.clients,
  public.appointments,
  public.documents,
  public.communications
TO authenticated;

-- integration_settings: Flutter only reads via stream(); all writes use service_role
-- Edge Functions (save-smtp-config, disconnect-integration, auth-google).
-- Note: Package B further revokes smtp_password column privileges from authenticated.
GRANT SELECT ON TABLE public.integration_settings TO authenticated;

-- Preserve service_role continuity for all Edge Functions and triggers.
GRANT ALL ON TABLE
  public.inventory,
  public.quotes,
  public.clients,
  public.appointments,
  public.integration_settings,
  public.documents,
  public.communications
TO service_role;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION QUERIES (read-only)
-- ============================================================================
/*
SELECT table_name, grantee, string_agg(privilege_type, ',' ORDER BY privilege_type) AS privs
FROM information_schema.table_privileges
WHERE table_schema = 'public'
  AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
GROUP BY 1, 2
ORDER BY 1, 2;
-- Expected:
--   * ZERO rows for 'anon' or 'PUBLIC'.
--   * 'authenticated': INSERT,SELECT,UPDATE on 6 tables; SELECT only on integration_settings.
--   * 'postgres' and 'service_role': all 7 privileges.

SELECT table_name, grantee, count(*) AS col_grant_rows
FROM information_schema.column_privileges
WHERE table_schema = 'public'
  AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
  AND grantee IN ('PUBLIC', 'anon')
GROUP BY 1, 2;
-- Expected: 0 rows.
*/

-- ============================================================================
-- FAILURE CONDITIONS
-- ============================================================================
-- * Missing table(s) -> transaction aborts cleanly (zero changes).
-- * Unexpected legacy client writing integration_settings directly -> fails
--   with 42501 permission denied (check Edge Function logs first).
--
-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: Do NOT re-grant PUBLIC, anon, DELETE, TRUNCATE, REFERENCES, or
-- TRIGGER (would restore unauthenticated exposure and destructive privileges).
-- Safe rollback ONLY if an unforeseen legacy authenticated client truly writes
-- integration_settings directly (NOT expected per repo evidence):
/*
-- PROPOSED ONLY — NOT EXECUTED
GRANT INSERT, UPDATE ON TABLE public.integration_settings TO authenticated;
*/
