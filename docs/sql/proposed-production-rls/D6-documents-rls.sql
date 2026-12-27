-- ============================================================================
-- Package D6: public.documents RLS (Legacy Table — Admin-Only Containment)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- IMPORTANT ARCHITECTURAL DISTINCTION:
--   * On origin/nightly (59eba988), DocumentService is RETIRED to a fail-closed
--     stub. Active private documents and ID scans live in client_documents and
--     client_id_scans behind audited Edge Functions + private R2 buckets.
--   * On origin/main (3abd3c62), DocumentService STILL writes public.documents
--     directly (with hardcoded 'uploaded_by_user_id': 'default-admin-uuid'!)
--     and uploads to Supabase Storage public bucket 'documents'.
--   * RLS on public.documents DOES NOT protect objects inside any Supabase
--     Storage or Cloudflare R2 bucket — bucket authorization must be audited
--     and hardened separately!
--
-- AUTHORIZATION MODEL (from RolePermissions.canAccessPrivateDocuments & router.dart):
--   * Shop admins ONLY (matches Decision D3/D4: artists and platform 'su'
--     have NO access to private documents).
--   * AFTER origin/nightly (59eba988) is deployed to production, revoke
--     INSERT/UPDATE as well so legacy public.documents becomes read-only
--     archive for shop admins (until archived/retired completely).
--   * Direct hard DELETE: DENIED.
--   * Anon, artists, and platform 'su': DENIED.
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_admin(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D6 aborted: Package C helpers missing.';
  END IF;
END;
$$;

-- Phase D6a (SAFE after nightly 59eba988 retires DocumentService on prod):
-- Read-only archive for shop admins only (no client INSERT/UPDATE/DELETE).
REVOKE ALL ON TABLE public.documents FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.documents TO authenticated;
GRANT ALL ON TABLE public.documents TO service_role;

DROP POLICY IF EXISTS "shop_admins_select_legacy_documents" ON public.documents;
CREATE POLICY "shop_admins_select_legacy_documents"
  ON public.documents FOR SELECT TO authenticated
  USING (public.is_shop_admin(org_id));

ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='documents';
-- Expected: relrowsecurity=true.

SELECT table_name, grantee, string_agg(privilege_type, ',' ORDER BY privilege_type) AS privs
FROM information_schema.table_privileges
WHERE table_schema='public' AND table_name='documents'
GROUP BY 1,2 ORDER BY 1,2;
-- Expected: authenticated=SELECT only, service_role=all 7, postgres=all 7, zero anon/PUBLIC.
*/

-- ============================================================================
-- FAILURE CONDITIONS & ROLLBACK
-- ============================================================================
-- * If run BEFORE origin/nightly (59eba988) reaches prod, legacy main clients
--   trying to upload via old DocumentService will get 42501 (expected — prefer
--   promoting nightly first!).
-- * PROHIBITED: NEVER disable RLS or grant access to artists, 'su', or anon.
