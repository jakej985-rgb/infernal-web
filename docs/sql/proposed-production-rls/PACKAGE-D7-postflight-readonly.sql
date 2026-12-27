-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D7-postflight-readonly.sql
-- Purpose: Read-only postflight for Package D7 (public.communications Model M-1)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
-- ============================================================================
WITH com AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text AS relacl
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
  WHERE c.relname='communications' AND c.relkind='r'
),
pols AS (
  SELECT policyname, cmd, roles, permissive, qual, with_check
  FROM pg_policies WHERE schemaname='public' AND tablename='communications'
),
checks AS (
  SELECT 1 AS ord, 'communications_rls_enabled_not_forced' AS check_name,
    CASE WHEN EXISTS (SELECT 1 FROM com WHERE relrowsecurity AND NOT relforcerowsecurity) THEN 'PASS' ELSE 'BLOCKED' END AS status,
    'ENABLE RLS only (not FORCE)' AS detail
  UNION ALL
  SELECT 2, 'exact_3_member_policies_zero_delete_zero_all',
    CASE WHEN (SELECT count(*) FROM pols) = 3
      AND (SELECT count(*) FROM pols WHERE cmd IN ('DELETE','ALL')) = 0
      AND EXISTS (SELECT 1 FROM pols WHERE policyname='shop_members_select_communications' AND cmd='SELECT' AND roles=ARRAY['authenticated']::name[] AND qual='is_shop_member(org_id)' AND with_check IS NULL)
      AND EXISTS (SELECT 1 FROM pols WHERE policyname='shop_members_insert_communications' AND cmd='INSERT' AND roles=ARRAY['authenticated']::name[] AND qual IS NULL AND with_check='is_shop_member(org_id)')
      AND EXISTS (SELECT 1 FROM pols WHERE policyname='shop_members_update_communications' AND cmd='UPDATE' AND roles=ARRAY['authenticated']::name[] AND qual='is_shop_member(org_id)' AND with_check='is_shop_member(org_id)')
      THEN 'PASS' ELSE 'BLOCKED' END,
    'exact 3 Model M-1 policies, 0 DELETE, 0 ALL'
  UNION ALL
  SELECT 3, 'communications_grants_exact_model_m1',
    CASE WHEN EXISTS (
      SELECT 1 FROM com WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'INSERT')
        AND has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND NOT has_table_privilege('authenticated', oid, 'MAINTAIN')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated arw, service_role all 8'
  UNION ALL
  SELECT 4, 'trigger_and_realtime_preserved',
    CASE WHEN EXISTS (SELECT 1 FROM pg_trigger tg JOIN com ON tg.tgrelid=com.oid WHERE NOT tg.tgisinternal AND tg.tgenabled='O' AND tg.tgname='on_communication_created_trigger')
      AND EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='communications')
      THEN 'PASS' ELSE 'BLOCKED' END,
    'on_communication_created_trigger active and in supabase_realtime'
)
SELECT 0 AS ord, 'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status='PASS') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status='BLOCKED')::text || ', pass=' || count(*) FILTER (WHERE status='PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks ORDER BY ord;
