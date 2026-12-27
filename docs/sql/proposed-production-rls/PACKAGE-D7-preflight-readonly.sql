-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D7-preflight-readonly.sql
-- Purpose: Read-only preflight for Package D7 (public.communications Model M-1)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
-- ============================================================================
WITH com AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text AS relacl,
         (SELECT count(*) FROM pg_policy p WHERE p.polrelid=c.oid) AS policy_count
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
  WHERE c.relname='communications' AND c.relkind='r'
),
checks AS (
  SELECT 1 AS ord, 'communications_11_cols_owned_by_postgres_rls_off' AS check_name,
    CASE WHEN EXISTS (SELECT 1 FROM com WHERE owner='postgres' AND NOT relrowsecurity AND NOT relforcerowsecurity AND policy_count=0)
      AND (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='communications') = 11
      THEN 'PASS' ELSE 'BLOCKED' END AS status,
    '11 cols, owner=postgres, RLS=false, FORCE=false, policies=0' AS detail
  UNION ALL
  SELECT 2, 'communications_package_a_grants_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM com WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'INSERT')
        AND has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated arw, service_role all 8'
  UNION ALL
  SELECT 3, 'is_shop_member_helper_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace AND n.nspname='public'
      WHERE p.proname='is_shop_member' AND md5(p.prosrc)='6d43d5c16c849527154685c604185d28'
        AND p.prosecdef AND p.proconfig=ARRAY['search_path=public, pg_temp']
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'Package C is_shop_member(text) intact'
  UNION ALL
  SELECT 4, 'trigger_on_communication_created_present',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_trigger tg JOIN com ON tg.tgrelid=com.oid
      JOIN pg_proc p ON p.oid=tg.tgfoid
      WHERE NOT tg.tgisinternal AND tg.tgenabled='O' AND tg.tgname='on_communication_created_trigger'
        AND pg_get_userbyid(p.proowner)='postgres' AND p.prosecdef
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'enabled SECDEF postgres-owned on_communication_created_trigger'
  UNION ALL
  SELECT 5, 'webhook_secret_prereq_mig40_mig44_note',
    'WARN',
    'prod on_communication_created() currently has proconfig=NULL and omits x-webhook-secret; apply Mig 40 + Mig 44 + Vault + nightly send-email together'
  UNION ALL
  SELECT 6, 'single_column_client_fk_note',
    'WARN',
    'communications_client_id_fkey references clients(id) (not composite org_id,client_id); tracked in Package F'
  UNION ALL
  SELECT 7, 'd7_header_comment_drift_note',
    'WARN',
    'D7 header lines 16-18 mention open artist decision; M-1 APPROVED in B2.21E'
)
SELECT 0 AS ord, 'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status <> 'BLOCKED') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status='BLOCKED')::text || ', warn=' || count(*) FILTER (WHERE status='WARN')::text || ', pass=' || count(*) FILTER (WHERE status='PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks ORDER BY ord;
