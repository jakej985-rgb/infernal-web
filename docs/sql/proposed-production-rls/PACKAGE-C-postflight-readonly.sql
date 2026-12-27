-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-C-postflight-readonly.sql
-- Purpose: Metadata-only post-execution verification for
--          docs/sql/proposed-production-rls/C-helper-function-compatibility.sql
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
--
-- Safety guarantees:
--   * Pure SELECT statements against PostgreSQL catalogs & information_schema.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero RLS/policy/function changes.
--   * Zero business-row reads, zero IDs, zero emails, zero secrets.
--   * Compares definition md5 hashes of the 4 helpers without dumping raw code.
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: POST-EXECUTION ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH expected_helpers(proname, identity_args, return_type) AS (
  VALUES
    ('current_shop_org_id', '', 'text'),
    ('current_shop_admin_org_id', '', 'text'),
    ('is_shop_member', 'p_org_id text', 'boolean'),
    ('is_shop_admin', 'p_org_id text', 'boolean')
),
actual_helpers AS (
  SELECT
    p.oid,
    p.proname,
    pg_get_function_identity_arguments(p.oid) AS identity_args,
    pg_get_function_result(p.oid) AS return_type,
    pg_get_userbyid(p.proowner) AS owner,
    p.prosecdef,
    p.provolatile::text AS provolatile,
    p.proconfig,
    p.proacl::text AS proacl,
    p.prosrc,
    md5(p.prosrc) AS prosrc_md5,
    has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
    has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
    has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
    has_function_privilege('service_role', p.oid, 'EXECUTE') AS sr_exec
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
  WHERE p.proname IN ('current_shop_org_id', 'current_shop_admin_org_id', 'is_shop_member', 'is_shop_admin')
),
matched AS (
  SELECT eh.proname, eh.identity_args, eh.return_type, ah.oid, ah.owner, ah.prosecdef,
         ah.provolatile, ah.proconfig, ah.proacl, ah.prosrc, ah.prosrc_md5,
         ah.public_exec, ah.anon_exec, ah.auth_exec, ah.sr_exec
  FROM expected_helpers eh
  LEFT JOIN actual_helpers ah
    ON ah.proname = eh.proname
   AND ah.identity_args = eh.identity_args
   AND ah.return_type = eh.return_type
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
    tt.table_name, tt.expect_auth_dml, c.oid,
    c.relrowsecurity AS rls_enabled,
    c.relforcerowsecurity AS rls_forced,
    c.relacl::text AS relacl,
    COALESCE((SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid), 0) AS policy_count
  FROM target_tables tt
  LEFT JOIN pg_namespace n ON n.nspname = 'public'
  LEFT JOIN pg_class c ON c.relnamespace = n.oid AND c.relname = tt.table_name
),
checks AS (
  SELECT 1 AS ord, 'exactly_4_expected_signatures_and_no_overloads' AS check_name,
    CASE WHEN (SELECT count(*) FROM matched WHERE oid IS NOT NULL) = 4
          AND (SELECT count(*) FROM actual_helpers) = 4
      THEN 'PASS' ELSE 'BLOCKED' END AS status,
    'matched=' || (SELECT count(*) FROM matched WHERE oid IS NOT NULL)::text
      || ', total_actual=' || (SELECT count(*) FROM actual_helpers)::text AS detail
  UNION ALL
  SELECT 2, 'all_4_owned_by_postgres',
    CASE WHEN (SELECT count(*) FROM matched WHERE owner = 'postgres') = 4
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected owner=postgres on all 4 helpers'
  UNION ALL
  SELECT 3, 'all_4_security_definer_and_stable',
    CASE WHEN (SELECT count(*) FROM matched WHERE prosecdef AND provolatile = 's') = 4
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected prosecdef=true and provolatile=s (STABLE) on all 4 helpers'
  UNION ALL
  SELECT 4, 'all_4_hardened_search_path_public_pg_temp',
    CASE WHEN (SELECT count(*) FROM matched WHERE proconfig = ARRAY['search_path=public, pg_temp']) = 4
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected proconfig={search_path=public, pg_temp} on all 4 helpers'
  UNION ALL
  SELECT 5, 'public_and_anon_execute_revoked_all_4',
    CASE WHEN (SELECT count(*) FROM matched WHERE NOT public_exec AND NOT anon_exec AND (proacl IS NULL OR (proacl NOT LIKE '{=%' AND proacl NOT LIKE '%,=%' AND proacl NOT LIKE '%anon=%'))) = 4
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected public_exec=false, anon_exec=false, zero PUBLIC/anon proacl ACEs'
  UNION ALL
  SELECT 6, 'authenticated_and_service_role_execute_granted_all_4',
    CASE WHEN (SELECT count(*) FROM matched WHERE auth_exec AND sr_exec) = 4
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected auth_exec=true and sr_exec=true on all 4 helpers'
  UNION ALL
  SELECT 7, 'helper_semantics_verified',
    CASE WHEN (
      (SELECT count(*) FROM matched WHERE proname = 'current_shop_org_id'
         AND prosrc LIKE '%public.users%'
         AND prosrc LIKE '%u.id::text = (SELECT auth.uid())::text%'
         AND prosrc LIKE '%u.is_deleted = false%'
         AND prosrc LIKE '%btrim(u.org_id) <> ''''%'
         AND prosrc LIKE '%''admin'', ''artist''%'
         AND prosrc NOT ILIKE '%''owner''%'
         AND prosrc NOT ILIKE '%''su''%'
         AND prosrc NOT ILIKE '%user_metadata%') = 1
      AND (SELECT count(*) FROM matched WHERE proname = 'current_shop_admin_org_id'
         AND prosrc LIKE '%public.users%'
         AND prosrc LIKE '%u.id::text = (SELECT auth.uid())::text%'
         AND prosrc LIKE '%u.is_deleted = false%'
         AND prosrc LIKE '%btrim(u.org_id) <> ''''%'
         AND prosrc LIKE '%lower(btrim(u.role)) = ''admin''%'
         AND prosrc NOT ILIKE '%''owner''%'
         AND prosrc NOT ILIKE '%''su''%'
         AND prosrc NOT ILIKE '%user_metadata%') = 1
      AND (SELECT count(*) FROM matched WHERE proname = 'is_shop_member'
         AND prosrc LIKE '%btrim(p_org_id) <> ''''%'
         AND prosrc LIKE '%public.current_shop_org_id()%'
         AND prosrc LIKE '%false%') = 1
      AND (SELECT count(*) FROM matched WHERE proname = 'is_shop_admin'
         AND prosrc LIKE '%btrim(p_org_id) <> ''''%'
         AND prosrc LIKE '%public.current_shop_admin_org_id()%'
         AND prosrc LIKE '%false%') = 1
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'verifies fail-closed semantics, text/uuid compat, su/owner exclusion, zero user_metadata'
  UNION ALL
  SELECT 8, 'package_a_baseline_and_rls_off_unchanged',
    CASE WHEN (
      SELECT count(*) FROM tbl_state ts
      WHERE ts.oid IS NOT NULL
        AND NOT ts.rls_enabled AND NOT ts.rls_forced AND ts.policy_count = 0
        AND ts.relacl NOT LIKE '{=%' AND ts.relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', ts.oid, 'SELECT')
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
    'confirms Package A intact and RLS=false/policies=0 on all 7 tables'
  UNION ALL
  SELECT 9, 'triggers_and_realtime_unchanged',
    CASE WHEN (
      SELECT count(*) FROM pg_trigger tg
      JOIN pg_class c ON c.oid = tg.tgrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      WHERE NOT tg.tgisinternal AND tg.tgenabled = 'O'
        AND c.relname IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
    ) = 3 AND (
      SELECT count(*) FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public'
        AND tablename IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected 3 active triggers and 7 tables in supabase_realtime'
)
SELECT
  0 AS ord,
  'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status = 'PASS') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status = 'BLOCKED')::text
    || ', pass=' || count(*) FILTER (WHERE status = 'PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks
ORDER BY ord;

-- ----------------------------------------------------------------------------
-- SECTION 2: RESULTING HELPER METADATA & HASHES (COMPARE TO PREFLIGHT!)
-- ----------------------------------------------------------------------------
SELECT jsonb_build_object(
  'captured_at_utc', now(),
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
  'new_helpers', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'proname', p.proname,
      'args', pg_get_function_identity_arguments(p.oid),
      'returns', pg_get_function_result(p.oid),
      'owner', pg_get_userbyid(p.proowner),
      'secdef', p.prosecdef,
      'volatile', p.provolatile::text,
      'proconfig', p.proconfig,
      'prosrc_md5', md5(p.prosrc),
      'public_exec', has_function_privilege('public', p.oid, 'EXECUTE'),
      'anon_exec', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'auth_exec', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'sr_exec', has_function_privilege('service_role', p.oid, 'EXECUTE')
    ) ORDER BY p.proname), '[]'::jsonb)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
    WHERE p.proname IN ('current_shop_org_id', 'current_shop_admin_org_id', 'is_shop_member', 'is_shop_admin')
  )
) AS package_c_postflight_snapshot;
