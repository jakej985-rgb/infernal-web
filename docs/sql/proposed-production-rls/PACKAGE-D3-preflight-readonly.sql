-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D3-preflight-readonly.sql
-- Purpose: Metadata-only pre-execution assertion checks for
--          docs/sql/proposed-production-rls/D3-clients-rls.sql (Model C-1)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED WITH MUTATIONS
--
-- Safety guarantees:
--   * Pure SELECT statements against PostgreSQL catalogs & information_schema.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero RLS/policy changes.
--   * Zero client names, emails, phones, addresses, IDs, org IDs, or secrets.
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: PRE-EXECUTION ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH cli AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner,
         c.relrowsecurity AS rls_enabled,
         c.relforcerowsecurity AS rls_forced,
         c.relacl::text AS relacl,
         (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
  WHERE c.relname = 'clients' AND c.relkind = 'r'
),
expected_helpers(proname, args, ret, md5_hash) AS (
  VALUES
    ('current_shop_org_id', '', 'text', 'b6f48de0cfd6eb396bfd037be50d86ff'),
    ('current_shop_admin_org_id', '', 'text', '9949522579f70f3b5cd7be7bcb15dfd4'),
    ('is_shop_member', 'p_org_id text', 'boolean', '6d43d5c16c849527154685c604185d28'),
    ('is_shop_admin', 'p_org_id text', 'boolean', '82ca701cb493da5f8f022dd7005a4872')
),
helper_ok AS (
  SELECT count(*) AS cnt
  FROM expected_helpers eh
  JOIN pg_proc p ON p.proname = eh.proname
  JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
  WHERE pg_get_function_identity_arguments(p.oid) = eh.args
    AND pg_get_function_result(p.oid) = eh.ret
    AND pg_get_userbyid(p.proowner) = 'postgres'
    AND p.prosecdef
    AND p.provolatile = 's'
    AND p.proconfig = ARRAY['search_path=public, pg_temp']
    AND md5(p.prosrc) = eh.md5_hash
    AND NOT has_function_privilege('public', p.oid, 'EXECUTE')
    AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
    AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
    AND has_function_privilege('service_role', p.oid, 'EXECUTE')
),
other5(table_name, expect_auth_dml) AS (
  VALUES
    ('quotes', true),
    ('appointments', true),
    ('integration_settings', false),
    ('documents', true),
    ('communications', true)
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
  SELECT 3, 'clients_exists_owned_by_postgres_expected_cols',
    CASE WHEN EXISTS (SELECT 1 FROM cli WHERE owner = 'postgres')
          AND (
            SELECT count(*) FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = 'clients'
              AND (
                (column_name = 'id' AND data_type = 'text' AND is_nullable = 'NO')
                OR (column_name = 'org_id' AND data_type = 'text' AND is_nullable = 'NO')
                OR (column_name = 'is_deleted' AND data_type = 'boolean' AND is_nullable = 'NO')
              )
          ) = 3
      THEN 'PASS' ELSE 'BLOCKED' END,
    'requires public.clients owned by postgres w/ id(text NN), org_id(text NN), is_deleted(boolean NN)'
  UNION ALL
  SELECT 4, 'clients_rls_off_and_zero_existing_policies',
    CASE WHEN EXISTS (SELECT 1 FROM cli WHERE NOT rls_enabled AND NOT rls_forced AND policy_count = 0)
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected relrowsecurity=false, relforcerowsecurity=false, policy_count=0'
  UNION ALL
  SELECT 5, 'clients_package_a_grants_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM cli
      WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND NOT has_table_privilege('anon', oid, 'INSERT')
        AND NOT has_table_privilege('anon', oid, 'UPDATE')
        AND NOT has_table_privilege('anon', oid, 'DELETE')
        AND NOT has_table_privilege('anon', oid, 'MAINTAIN')
        AND has_table_privilege('authenticated', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'INSERT')
        AND has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND NOT has_table_privilege('authenticated', oid, 'TRUNCATE')
        AND NOT has_table_privilege('authenticated', oid, 'REFERENCES')
        AND NOT has_table_privilege('authenticated', oid, 'TRIGGER')
        AND NOT has_table_privilege('authenticated', oid, 'MAINTAIN')
        AND has_table_privilege('service_role', oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated arw, service_role all 8 PG 17 privs'
  UNION ALL
  SELECT 6, 'package_c_helpers_present_and_exact_md5',
    CASE WHEN (SELECT cnt FROM helper_ok) = 4 THEN 'PASS' ELSE 'BLOCKED' END,
    'matched=' || (SELECT cnt FROM helper_ok)::text || '/4'
  UNION ALL
  SELECT 7, 'd1_inventory_rls_and_3_policies_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      WHERE c.relname = 'inventory' AND c.relrowsecurity AND NOT c.relforcerowsecurity
        AND (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) = 3
        AND (SELECT count(*) FROM pg_policies WHERE schemaname='public' AND tablename='inventory' AND cmd='DELETE') = 0
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'confirms D1 inventory RLS=true, FORCE=false, 3 policies, 0 DELETE'
  UNION ALL
  SELECT 8, 'other_5_tables_package_a_and_rls_off_intact',
    CASE WHEN (
      SELECT count(*) FROM other5 o
      JOIN pg_class c ON c.relname = o.table_name
      JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      WHERE NOT c.relrowsecurity AND NOT c.relforcerowsecurity
        AND (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) = 0
        AND c.relacl::text NOT LIKE '{=%' AND c.relacl::text NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', c.oid, 'SELECT')
        AND NOT has_table_privilege('anon', c.oid, 'MAINTAIN')
        AND has_table_privilege('authenticated', c.oid, 'SELECT')
        AND (CASE WHEN o.expect_auth_dml
                  THEN has_table_privilege('authenticated', c.oid, 'INSERT') AND has_table_privilege('authenticated', c.oid, 'UPDATE')
                  ELSE NOT has_table_privilege('authenticated', c.oid, 'INSERT') AND NOT has_table_privilege('authenticated', c.oid, 'UPDATE')
             END)
        AND NOT has_table_privilege('authenticated', c.oid, 'DELETE')
        AND has_table_privilege('service_role', c.oid, 'MAINTAIN')
    ) = 5 THEN 'PASS' ELSE 'BLOCKED' END,
    'verifies quotes/appointments/integration_settings/documents/communications untouched'
  UNION ALL
  SELECT 9, 'clients_trigger_active_and_owned_by_postgres',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_trigger tg JOIN cli ON tg.tgrelid = cli.oid
      JOIN pg_proc p ON p.oid = tg.tgfoid
      WHERE NOT tg.tgisinternal AND tg.tgenabled = 'O'
        AND tg.tgname = 'on_client_changes_trigger'
        AND pg_get_userbyid(p.proowner) = 'postgres' AND p.prosecdef
    ) AND (
      SELECT count(*) FROM pg_trigger tg JOIN cli ON tg.tgrelid = cli.oid WHERE NOT tg.tgisinternal
    ) = 1 THEN 'PASS' ELSE 'BLOCKED' END,
    'expects exactly 1 enabled SECDEF postgres-owned trigger: on_client_changes_trigger'
  UNION ALL
  SELECT 10, 'clients_in_realtime_zero_views_zero_unexpected_funcs',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'clients'
    ) AND NOT EXISTS (
      SELECT 1 FROM pg_rewrite r JOIN pg_class vc ON vc.oid = r.ev_class AND vc.relkind IN ('v','m')
      JOIN pg_depend d ON d.objid = r.oid AND d.deptype = 'n'
      JOIN pg_class tc ON tc.oid = d.refobjid JOIN pg_namespace tn ON tn.oid = tc.relnamespace AND tn.nspname = 'public'
      WHERE tc.relname = 'clients' AND vc.oid <> tc.oid
    ) AND NOT EXISTS (
      SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
      WHERE p.prosrc ~* '\mclients\M' AND p.proname <> 'guard_claimed_shop_request_update'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'excludes known error-string false positive guard_claimed_shop_request_update'
  UNION ALL
  SELECT 11, 'no_unexpected_role_inheritance',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM pg_auth_members m JOIN pg_roles mr ON mr.oid = m.member
      WHERE mr.rolname IN ('anon', 'authenticated')
         OR (mr.rolname = 'authenticator' AND mr.rolinherit)
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'zero unexpected memberships'
  UNION ALL
  SELECT 12, 'no_active_owner_role_rows_on_users',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM public.users
      WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'owner'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'aggregate existence check only — zero rows/IDs returned'
  UNION ALL
  SELECT 13, 'd3_header_comment_drift_note',
    'WARN',
    'D3 header lines 2/17-18 mention open soft-delete question; C-1 APPROVED in B2.21E finalized shop-member RW'
)
SELECT
  0 AS ord,
  'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status <> 'BLOCKED') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status = 'BLOCKED')::text
    || ', warn=' || count(*) FILTER (WHERE status = 'WARN')::text
    || ', pass=' || count(*) FILTER (WHERE status = 'PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks
ORDER BY ord;

-- ----------------------------------------------------------------------------
-- SECTION 2: BASELINE HASHES FOR POSTFLIGHT DIFF (metadata + count only)
-- ----------------------------------------------------------------------------
SELECT jsonb_build_object(
  'captured_at_utc', now(),
  'db_name', current_database(),
  'executor_role', current_user,
  'clients_row_count_only', (SELECT count(*) FROM public.clients),
  'clients_relacl_rls', (
    SELECT jsonb_build_object('relacl', c.relacl::text, 'rls', c.relrowsecurity, 'rls_forced', c.relforcerowsecurity, 'policies', (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid))
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public' WHERE c.relname = 'clients'
  ),
  'd1_inventory_policies_hash', (
    SELECT md5(COALESCE(string_agg(
      policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
      '|' ORDER BY policyname
    ), ''))
    FROM pg_policies WHERE schemaname = 'public' AND tablename = 'inventory'
  ),
  'other_5_tables_acl_rls_hash', (
    SELECT md5(COALESCE(string_agg(
      c.relname || ':' || COALESCE(c.relacl::text, '') || ':' || c.relrowsecurity::text || ':'
        || c.relforcerowsecurity::text || ':' || (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid)::text,
      '|' ORDER BY c.relname
    ), ''))
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
    WHERE c.relname IN ('quotes','appointments','integration_settings','documents','communications')
  ),
  'package_c_helpers_hash', (
    SELECT md5(COALESCE(string_agg(
      p.proname || ':' || pg_get_function_identity_arguments(p.oid) || ':' || pg_get_userbyid(p.proowner) || ':'
        || p.prosecdef::text || ':' || COALESCE(p.proconfig::text, '') || ':' || COALESCE(p.proacl::text, '') || ':' || md5(p.prosrc),
      '|' ORDER BY p.proname
    ), ''))
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
    WHERE p.proname IN ('current_shop_org_id', 'current_shop_admin_org_id', 'is_shop_member', 'is_shop_admin')
  ),
  'all_7_triggers_hash', (
    SELECT md5(COALESCE(string_agg(
      c.relname || ':' || tg.tgname || ':' || tg.tgenabled::text || ':' || pg_get_triggerdef(tg.oid),
      '|' ORDER BY c.relname, tg.tgname
    ), ''))
    FROM pg_trigger tg JOIN pg_class c ON c.oid = tg.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
    WHERE NOT tg.tgisinternal
      AND c.relname IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
  ),
  'realtime_pub_hash', (
    SELECT md5(COALESCE(string_agg(schemaname || '.' || tablename, ',' ORDER BY schemaname, tablename), ''))
    FROM pg_publication_tables WHERE pubname = 'supabase_realtime'
  )
) AS d3_preflight_snapshot;
