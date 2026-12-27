-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D6-postflight-readonly.sql
-- Purpose: Read-only postflight for Package D6 (public.documents admin-only read archive)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
-- ============================================================================
WITH doc AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text AS relacl
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
  WHERE c.relname='documents' AND c.relkind='r'
),
pols AS (
  SELECT policyname, cmd, roles, permissive, qual, with_check
  FROM pg_policies WHERE schemaname='public' AND tablename='documents'
),
checks AS (
  SELECT 1 AS ord, 'documents_rls_enabled_not_forced' AS check_name,
    CASE WHEN EXISTS (SELECT 1 FROM doc WHERE relrowsecurity AND NOT relforcerowsecurity) THEN 'PASS' ELSE 'BLOCKED' END AS status,
    'ENABLE RLS only (not FORCE)' AS detail
  UNION ALL
  SELECT 2, 'exact_1_admin_select_policy',
    CASE WHEN (SELECT count(*) FROM pols) = 1
      AND EXISTS (
        SELECT 1 FROM pols WHERE policyname='shop_admins_select_legacy_documents'
          AND cmd='SELECT' AND roles=ARRAY['authenticated']::name[] AND permissive='PERMISSIVE'
          AND qual='is_shop_admin(org_id)' AND with_check IS NULL
      ) THEN 'PASS' ELSE 'BLOCKED' END,
    '1 SELECT policy TO authenticated USING (is_shop_admin(org_id))'
  UNION ALL
  SELECT 3, 'documents_read_only_archive_grants',
    CASE WHEN EXISTS (
      SELECT 1 FROM doc WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'SELECT')
        AND NOT has_table_privilege('authenticated', oid, 'INSERT')
        AND NOT has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND NOT has_table_privilege('authenticated', oid, 'MAINTAIN')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated SELECT only, service_role all 8'
)
SELECT 0 AS ord, 'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status='PASS') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status='BLOCKED')::text || ', pass=' || count(*) FILTER (WHERE status='PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks ORDER BY ord;
