-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-B-D5-postflight-readonly.sql
-- Purpose: Coordinated postflight for Package B + Package D5
--          (smtp_password column revoked + 10-col SELECT + admin-only RLS)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
-- ============================================================================
WITH iset AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text AS relacl
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
  WHERE c.relname='integration_settings' AND c.relkind='r'
),
pols AS (
  SELECT policyname, cmd, roles, permissive, qual, with_check
  FROM pg_policies WHERE schemaname='public' AND tablename='integration_settings'
),
checks AS (
  SELECT 1 AS ord, 'integration_settings_rls_enabled_not_forced' AS check_name,
    CASE WHEN EXISTS (SELECT 1 FROM iset WHERE relrowsecurity AND NOT relforcerowsecurity) THEN 'PASS' ELSE 'BLOCKED' END AS status,
    'ENABLE RLS only (not FORCE)' AS detail
  UNION ALL
  SELECT 2, 'exact_1_admin_select_policy',
    CASE WHEN (SELECT count(*) FROM pols) = 1
      AND EXISTS (
        SELECT 1 FROM pols WHERE policyname='shop_admins_select_integration_settings'
          AND cmd='SELECT' AND roles=ARRAY['authenticated']::name[] AND permissive='PERMISSIVE'
          AND qual='is_shop_admin(org_id)' AND with_check IS NULL
      ) THEN 'PASS' ELSE 'BLOCKED' END,
    '1 SELECT policy TO authenticated USING (is_shop_admin(org_id))'
  UNION ALL
  SELECT 3, 'smtp_password_zero_client_privs',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM information_schema.column_privileges
      WHERE table_schema='public' AND table_name='integration_settings' AND column_name='smtp_password'
        AND grantee IN ('PUBLIC','anon','authenticated')
    ) AND EXISTS (
      SELECT 1 FROM iset WHERE NOT has_column_privilege('anon', oid, 'smtp_password', 'SELECT')
        AND NOT has_column_privilege('authenticated', oid, 'smtp_password', 'SELECT')
        AND NOT has_column_privilege('authenticated', oid, 'smtp_password', 'UPDATE')
        AND has_column_privilege('service_role', oid, 'smtp_password', 'SELECT')
        AND has_column_privilege('service_role', oid, 'smtp_password', 'UPDATE')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon/authenticated zero privs on smtp_password; service_role retained'
  UNION ALL
  SELECT 4, 'authenticated_exact_10_non_secret_select_cols',
    CASE WHEN (
      SELECT count(*) FROM information_schema.column_privileges
      WHERE table_schema='public' AND table_name='integration_settings'
        AND grantee='authenticated' AND privilege_type='SELECT'
        AND column_name IN ('org_id','type','google_connected','google_email','google_scopes','smtp_connected','smtp_host','smtp_port','smtp_user','updated_at')
    ) = 10
    AND (
      SELECT count(*) FROM information_schema.column_privileges
      WHERE table_schema='public' AND table_name='integration_settings' AND grantee='authenticated'
    ) = 10 THEN 'PASS' ELSE 'BLOCKED' END,
    'authenticated holds SELECT on exact 10 non-secret columns only'
  UNION ALL
  SELECT 5, 'no_table_level_client_write_privs',
    CASE WHEN EXISTS (
      SELECT 1 FROM iset WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND NOT has_table_privilege('authenticated', oid, 'SELECT')
        AND NOT has_table_privilege('authenticated', oid, 'INSERT')
        AND NOT has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'zero table-level grants for PUBLIC/anon/authenticated; service_role all 8'
  UNION ALL
  SELECT 6, 'smtp_password_column_still_present_for_legacy_disconnect',
    CASE WHEN EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema='public' AND table_name='integration_settings' AND column_name='smtp_password'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'column retained until nightly disconnect-integration promoted'
)
SELECT 0 AS ord, 'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status='PASS') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status='BLOCKED')::text || ', pass=' || count(*) FILTER (WHERE status='PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks ORDER BY ord;
