-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-B-D5-preflight-readonly.sql
-- Purpose: Coordinated read-only preflight for Package B + Package D5
--          (public.integration_settings column protection + admin-only RLS)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
--
-- Safety guarantees: ZERO DDL/DML; ZERO secret values or ciphertexts read.
-- ============================================================================
WITH iset AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text AS relacl,
         (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
  WHERE c.relname = 'integration_settings' AND c.relkind = 'r'
),
isec AS (
  SELECT c.oid, c.relrowsecurity, c.relacl::text AS relacl,
         (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
  WHERE c.relname = 'integration_secrets' AND c.relkind = 'r'
),
checks AS (
  SELECT 1 AS ord, 'pg_major_version_17' AS check_name,
    CASE WHEN current_setting('server_version_num')::int / 10000 = 17 THEN 'PASS' ELSE 'BLOCKED' END AS status,
    current_setting('server_version') AS detail
  UNION ALL
  SELECT 2, 'executor_can_alter_as_postgres',
    CASE WHEN pg_has_role(current_user, 'postgres', 'MEMBER') THEN 'PASS' ELSE 'BLOCKED' END,
    'current_user=' || current_user
  UNION ALL
  SELECT 3, 'integration_settings_11_cols_incl_smtp_password',
    CASE WHEN EXISTS (SELECT 1 FROM iset WHERE owner = 'postgres')
      AND (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='integration_settings') = 11
      AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='integration_settings' AND column_name='smtp_password')
      AND (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='integration_settings'
           AND column_name IN ('org_id','type','google_connected','google_email','google_scopes','smtp_connected','smtp_host','smtp_port','smtp_user','updated_at')) = 10
      THEN 'PASS' ELSE 'BLOCKED' END,
    '11 cols: 10 non-secret + legacy smtp_password'
  UNION ALL
  SELECT 4, 'integration_settings_rls_off_zero_policies',
    CASE WHEN EXISTS (SELECT 1 FROM iset WHERE NOT relrowsecurity AND NOT relforcerowsecurity AND policy_count = 0)
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected RLS=false, FORCE=false, policies=0 before D5'
  UNION ALL
  SELECT 5, 'integration_settings_package_a_grants_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM iset
      WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'SELECT')
        AND NOT has_table_privilege('authenticated', oid, 'INSERT')
        AND NOT has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated SELECT only, service_role all 8'
  UNION ALL
  SELECT 6, 'is_shop_admin_helper_exact_md5',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace AND n.nspname='public'
      WHERE p.proname='is_shop_admin' AND pg_get_function_identity_arguments(p.oid)='p_org_id text'
        AND p.prosecdef AND p.proconfig = ARRAY['search_path=public, pg_temp']
        AND md5(p.prosrc)='82ca701cb493da5f8f022dd7005a4872'
        AND NOT has_function_privilege('public', p.oid, 'EXECUTE')
        AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'Package C is_shop_admin(text) intact'
  UNION ALL
  SELECT 7, 'origin_nightly_explicit_projection_prereq',
    'WARN',
    'CRITICAL PREREQ: promote origin/nightly (>= a1ebf164) integration_service.dart FIRST (origin/main uses .stream() SELECT * -> 42501!)'
  UNION ALL
  SELECT 8, 'legacy_cbc_credential_in_integration_secrets',
    'WARN',
    'cbc_rows=' || (SELECT count(*) FROM public.integration_secrets WHERE smtp_password ~ '^[0-9a-fA-F]{32}:[0-9a-fA-F]+$')::text
      || ', gcm_rows=' || (SELECT count(*) FROM public.integration_secrets WHERE smtp_password LIKE 'gcm:v1:%')::text
      || ' — re-save SMTP creds or run one-time CBC->GCM cutover when promoting nightly Edge Functions'
  UNION ALL
  SELECT 9, 'integration_secrets_excess_grants_note',
    'WARN',
    'rls=' || (SELECT relrowsecurity::text FROM isec)
      || ', anon_has_table_priv=' || (SELECT has_table_privilege('anon', oid, 'SELECT')::text FROM isec)
      || ', auth_has_table_priv=' || (SELECT has_table_privilege('authenticated', oid, 'SELECT')::text FROM isec)
      || ' (mitigated by qual=false policy; recommend separate REVOKE)'
  UNION ALL
  SELECT 10, 'integrations_page_no_ui_admin_guard_note',
    'WARN',
    'non-admin artists visiting /settings/integrations see empty config (fail-closed)'
)
SELECT 0 AS ord, 'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status <> 'BLOCKED') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status='BLOCKED')::text || ', warn=' || count(*) FILTER (WHERE status='WARN')::text || ', pass=' || count(*) FILTER (WHERE status='PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks ORDER BY ord;
