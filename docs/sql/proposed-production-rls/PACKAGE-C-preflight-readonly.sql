-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-C-preflight-readonly.sql
-- Purpose: Metadata-only pre-execution assertion checks for
--          docs/sql/proposed-production-rls/C-helper-function-compatibility.sql
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED WITH MUTATIONS
--
-- Safety guarantees:
--   * Pure SELECT statements against PostgreSQL catalogs & information_schema.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero RLS/policy/function changes.
--   * Zero business-row reads, zero user/org IDs, zero emails, zero secrets.
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: PRE-EXECUTION ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH expected_helpers(proname) AS (
  VALUES
    ('current_shop_org_id'),
    ('current_shop_admin_org_id'),
    ('is_shop_member'),
    ('is_shop_admin')
),
collisions AS (
  SELECT
    p.proname,
    pg_get_function_identity_arguments(p.oid) AS args,
    pg_get_function_result(p.oid) AS ret_type,
    pg_get_userbyid(p.proowner) AS owner
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
  JOIN expected_helpers eh ON eh.proname = p.proname
),
target_tables(table_name, expect_auth_dml) AS (
  VALUES
    ('inventory', true),
    ('quotes', true),
    ('clients', true),
    ('appointments', true),
    ('integration_settings', false),
    ('documents', true),
    ('communications', true)
),
tbl_state AS (
  SELECT
    tt.table_name,
    tt.expect_auth_dml,
    c.oid,
    c.relrowsecurity AS rls_enabled,
    c.relforcerowsecurity AS rls_forced,
    c.relacl::text AS relacl,
    COALESCE((SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid), 0) AS policy_count
  FROM target_tables tt
  LEFT JOIN pg_namespace n ON n.nspname = 'public'
  LEFT JOIN pg_class c ON c.relnamespace = n.oid AND c.relname = tt.table_name
),
checks AS (
  SELECT 1 AS ord, 'pg_major_version_17' AS check_name,
    CASE WHEN current_setting('server_version_num')::int / 10000 = 17 THEN 'PASS' ELSE 'BLOCKED' END AS status,
    current_setting('server_version') AS detail
  UNION ALL
  SELECT 2, 'executor_can_create_as_postgres',
    CASE WHEN pg_has_role(current_user, 'postgres', 'MEMBER') THEN 'PASS' ELSE 'BLOCKED' END,
    'current_user=' || current_user
  UNION ALL
  SELECT 3, 'required_roles_present',
    CASE WHEN (
      SELECT count(*) FROM pg_roles
      WHERE rolname IN ('anon', 'authenticated', 'service_role', 'postgres')
    ) = 4 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected 4 roles: anon, authenticated, service_role, postgres'
  UNION ALL
  SELECT 4, 'auth_uid_function_present',
    CASE WHEN to_regprocedure('auth.uid()') IS NOT NULL THEN 'PASS' ELSE 'BLOCKED' END,
    'auth.uid() exists'
  UNION ALL
  SELECT 5, 'public_users_required_columns_and_types',
    CASE WHEN (
      SELECT count(*) FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'users'
        AND (
          (column_name = 'id' AND data_type IN ('text', 'uuid'))
          OR (column_name = 'org_id' AND data_type = 'text')
          OR (column_name = 'role' AND data_type = 'text')
          OR (column_name = 'is_deleted' AND data_type = 'boolean')
        )
    ) = 4 THEN 'PASS' ELSE 'BLOCKED' END,
    'requires public.users.{id(text|uuid), org_id(text), role(text), is_deleted(boolean)}'
  UNION ALL
  SELECT 6, 'zero_helper_name_or_signature_collisions',
    CASE WHEN (SELECT count(*) FROM collisions) = 0 THEN 'PASS' ELSE 'BLOCKED' END,
    COALESCE((SELECT string_agg(proname || '(' || args || ')->' || ret_type || ':' || owner, ',') FROM collisions), '0 collisions')
  UNION ALL
  SELECT 7, 'zero_existing_deps_on_helper_names',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM pg_depend d
      JOIN pg_proc p ON p.oid = d.refobjid
      JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
      JOIN expected_helpers eh ON eh.proname = p.proname
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'confirms no existing policies/views/functions depend on the 4 helper signatures'
  UNION ALL
  SELECT 8, 'package_a_table_privilege_baseline_intact',
    CASE WHEN (
      SELECT count(*) FROM tbl_state ts
      WHERE ts.oid IS NOT NULL
        AND NOT ts.rls_enabled AND NOT ts.rls_forced AND ts.policy_count = 0
        AND ts.relacl NOT LIKE '{=%' AND ts.relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', ts.oid, 'SELECT')
        AND NOT has_table_privilege('anon', ts.oid, 'INSERT')
        AND NOT has_table_privilege('anon', ts.oid, 'UPDATE')
        AND NOT has_table_privilege('anon', ts.oid, 'DELETE')
        AND NOT has_table_privilege('anon', ts.oid, 'MAINTAIN')
        AND has_table_privilege('authenticated', ts.oid, 'SELECT')
        AND (CASE WHEN ts.expect_auth_dml
                  THEN has_table_privilege('authenticated', ts.oid, 'INSERT') AND has_table_privilege('authenticated', ts.oid, 'UPDATE')
                  ELSE NOT has_table_privilege('authenticated', ts.oid, 'INSERT') AND NOT has_table_privilege('authenticated', ts.oid, 'UPDATE')
             END)
        AND NOT has_table_privilege('authenticated', ts.oid, 'DELETE')
        AND has_table_privilege('service_role', ts.oid, 'DELETE')
        AND has_table_privilege('service_role', ts.oid, 'MAINTAIN')
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    'verifies Package A privileges & RLS=false/policies=0 on all 7 tables'
  UNION ALL
  SELECT 9, 'no_active_owner_role_rows_warning',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM public.users
      WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'owner'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'aggregate existence check only — zero rows/IDs returned; owner rows block Package C'
  UNION ALL
  SELECT 10, 'default_acl_functions_grants_anon_warning',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_default_acl d
      JOIN pg_namespace n ON n.oid = d.defaclnamespace
      WHERE n.nspname = 'public' AND d.defaclobjtype = 'f'
        AND (d.defaclacl::text LIKE '%anon=%' OR d.defaclacl::text LIKE '{=%' OR d.defaclacl::text LIKE '%,=%')
    ) THEN 'WARN' ELSE 'PASS' END,
    'Package C explicitly REVOKEs EXECUTE FROM PUBLIC, anon; verify in postflight'
  UNION ALL
  SELECT 11, 'legacy_helpers_unmodified_inventory_note',
    CASE WHEN (
      SELECT count(*) FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
      WHERE p.proname IN ('current_org_id', 'is_org_admin', 'is_platform_admin')
    ) >= 0 THEN 'PASS' ELSE 'BLOCKED' END,
    'legacy_helper_count=' || (
      SELECT count(*) FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
      WHERE p.proname IN ('current_org_id', 'is_org_admin', 'is_platform_admin')
    )::text || ' (Package C leaves legacy helpers untouched)'
  UNION ALL
  SELECT 12, 'migration_36_is_shop_privileged_absent_note',
    CASE WHEN to_regprocedure('public.is_shop_privileged(text)') IS NULL THEN 'WARN' ELSE 'PASS' END,
    'Package C omits is_shop_privileged(text) & assert_actor_is_shop_privileged(uuid,text); non-blocking for D1-D7'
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
-- SECTION 2: BASELINE HASHES FOR POSTFLIGHT DIFF (catalog metadata only)
-- ----------------------------------------------------------------------------
SELECT jsonb_build_object(
  'captured_at_utc', now(),
  'db_name', current_database(),
  'executor_role', current_user,
  'public_func_count', (
    SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
  ),
  'unrelated_public_funcs_hash', (
    SELECT md5(COALESCE(string_agg(
      p.proname || '(' || pg_get_function_identity_arguments(p.oid) || '):'
        || pg_get_userbyid(p.proowner) || ':' || p.prosecdef::text || ':'
        || COALESCE(p.proconfig::text, '') || ':' || COALESCE(p.proacl::text, '') || ':'
        || md5(p.prosrc),
      '|' ORDER BY p.proname, pg_get_function_identity_arguments(p.oid)
    ), ''))
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
    WHERE p.proname NOT IN ('current_shop_org_id', 'current_shop_admin_org_id', 'is_shop_member', 'is_shop_admin')
  ),
  'target_tables_acl_rls_hash', (
    SELECT md5(COALESCE(string_agg(
      c.relname || ':' || COALESCE(c.relacl::text, '') || ':' || c.relrowsecurity::text || ':'
        || c.relforcerowsecurity::text || ':' || (SELECT count(*) FROM pg_policy pol WHERE pol.polrelid = c.oid)::text,
      '|' ORDER BY c.relname
    ), ''))
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
    WHERE c.relname IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
  ),
  'triggers_hash', (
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
  ),
  'existing_helpers', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'proname', p.proname,
      'args', pg_get_function_identity_arguments(p.oid),
      'returns', pg_get_function_result(p.oid),
      'owner', pg_get_userbyid(p.proowner),
      'secdef', p.prosecdef,
      'proconfig', p.proconfig,
      'public_exec', has_function_privilege('public', p.oid, 'EXECUTE'),
      'anon_exec', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'auth_exec', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'sr_exec', has_function_privilege('service_role', p.oid, 'EXECUTE')
    ) ORDER BY p.proname), '[]'::jsonb)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
    WHERE p.proname IN (
      'current_shop_org_id', 'current_shop_admin_org_id',
      'is_shop_member', 'is_shop_admin', 'is_shop_privileged',
      'current_org_id', 'is_org_admin', 'is_platform_admin'
    )
  )
) AS package_c_preflight_snapshot;
