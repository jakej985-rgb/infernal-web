-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D2-postflight-readonly.sql
-- Purpose: Metadata-only post-execution verification for
--          docs/sql/proposed-production-rls/D2-quotes-rls.sql (Model Q-B)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
--
-- Safety guarantees:
--   * Pure SELECT statements against PostgreSQL catalogs & pg_policies.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero RLS/policy changes.
--   * Zero quote contents, client PII, financials, IDs, or secrets.
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: POST-EXECUTION ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH qt AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner,
         c.relrowsecurity AS rls_enabled,
         c.relforcerowsecurity AS rls_forced,
         c.relacl::text AS relacl
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
  WHERE c.relname = 'quotes' AND c.relkind = 'r'
),
pols AS (
  SELECT policyname, cmd, roles, permissive, qual, with_check
  FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'quotes'
),
expected_expr(expr) AS (
  SELECT '(is_shop_admin(org_id) OR (is_shop_member(org_id) AND (artist_id = (( SELECT auth.uid() AS uid))::text)))'
),
expected_helpers(proname, md5_hash) AS (
  VALUES
    ('current_shop_org_id', 'b6f48de0cfd6eb396bfd037be50d86ff'),
    ('current_shop_admin_org_id', '9949522579f70f3b5cd7be7bcb15dfd4'),
    ('is_shop_member', '6d43d5c16c849527154685c604185d28'),
    ('is_shop_admin', '82ca701cb493da5f8f022dd7005a4872')
),
other3(table_name, expect_auth_dml) AS (
  VALUES
    ('integration_settings', false),
    ('documents', true),
    ('communications', true)
),
checks AS (
  SELECT 1 AS ord, 'quotes_rls_enabled_and_not_forced' AS check_name,
    CASE WHEN EXISTS (SELECT 1 FROM qt WHERE rls_enabled AND NOT rls_forced)
      THEN 'PASS' ELSE 'BLOCKED' END AS status,
    'D2 executes ENABLE ROW LEVEL SECURITY (not FORCE; service_role/postgres bypass RLS)' AS detail
  UNION ALL
  SELECT 2, 'quotes_exact_3_policies_zero_delete_zero_all',
    CASE WHEN (SELECT count(*) FROM pols) = 3
          AND (SELECT count(*) FROM pols WHERE cmd = 'DELETE') = 0
          AND (SELECT count(*) FROM pols WHERE cmd = 'ALL') = 0
      THEN 'PASS' ELSE 'BLOCKED' END,
    'total=' || (SELECT count(*) FROM pols)::text
      || ', delete=' || (SELECT count(*) FROM pols WHERE cmd = 'DELETE')::text
      || ', all=' || (SELECT count(*) FROM pols WHERE cmd = 'ALL')::text
  UNION ALL
  SELECT 3, 'select_policy_exact_qb_using',
    CASE WHEN EXISTS (
      SELECT 1 FROM pols, expected_expr e
      WHERE policyname = 'quotes_select_admin_or_own_artist'
        AND cmd = 'SELECT'
        AND roles = ARRAY['authenticated']::name[]
        AND permissive = 'PERMISSIVE'
        AND qual = e.expr
        AND with_check IS NULL
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'FOR SELECT TO authenticated USING (Q-B admin OR member+own artist_id)'
  UNION ALL
  SELECT 4, 'insert_policy_exact_qb_with_check',
    CASE WHEN EXISTS (
      SELECT 1 FROM pols, expected_expr e
      WHERE policyname = 'quotes_insert_admin_or_own_artist'
        AND cmd = 'INSERT'
        AND roles = ARRAY['authenticated']::name[]
        AND permissive = 'PERMISSIVE'
        AND qual IS NULL
        AND with_check = e.expr
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'FOR INSERT TO authenticated WITH CHECK (Q-B admin OR member+own artist_id)'
  UNION ALL
  SELECT 5, 'update_policy_exact_qb_using_and_with_check',
    CASE WHEN EXISTS (
      SELECT 1 FROM pols, expected_expr e
      WHERE policyname = 'quotes_update_admin_or_own_artist'
        AND cmd = 'UPDATE'
        AND roles = ARRAY['authenticated']::name[]
        AND permissive = 'PERMISSIVE'
        AND qual = e.expr
        AND with_check = e.expr
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'FOR UPDATE TO authenticated USING (Q-B) WITH CHECK (Q-B)'
  UNION ALL
  SELECT 6, 'quotes_grants_exact_model_qb',
    CASE WHEN EXISTS (
      SELECT 1 FROM qt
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
        AND owner = 'postgres'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated arw, service_role all 8, owner=postgres'
  UNION ALL
  SELECT 7, 'policies_depend_on_both_helpers',
    CASE WHEN (
      SELECT count(DISTINCT p.proname)
      FROM pg_depend d
      JOIN pg_policy pol ON pol.oid = d.objid
      JOIN qt ON pol.polrelid = qt.oid
      JOIN pg_proc p ON p.oid = d.refobjid
      JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
      WHERE p.proname IN ('is_shop_admin', 'is_shop_member')
    ) = 2 THEN 'PASS' ELSE 'BLOCKED' END,
    'confirms policies depend on both public.is_shop_admin and public.is_shop_member'
  UNION ALL
  SELECT 8, 'd1_inventory_unchanged',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      WHERE c.relname = 'inventory' AND c.relrowsecurity AND NOT c.relforcerowsecurity
        AND (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) = 3
    ) AND (
      SELECT md5(COALESCE(string_agg(
        policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
        '|' ORDER BY policyname
      ), ''))
      FROM pg_policies WHERE schemaname = 'public' AND tablename = 'inventory'
    ) = '56189752c1d88af721df4af79f7778fd'
    THEN 'PASS' ELSE 'BLOCKED' END,
    'D1 inventory hash=56189752c1d88af721df4af79f7778fd'
  UNION ALL
  SELECT 9, 'd3_clients_unchanged',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      WHERE c.relname = 'clients' AND c.relrowsecurity AND NOT c.relforcerowsecurity
        AND (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) = 3
    ) AND (
      SELECT md5(COALESCE(string_agg(
        policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
        '|' ORDER BY policyname
      ), ''))
      FROM pg_policies WHERE schemaname = 'public' AND tablename = 'clients'
    ) = 'f7f263271f48897b176364d763d5d1ac'
    THEN 'PASS' ELSE 'BLOCKED' END,
    'D3 clients hash=f7f263271f48897b176364d763d5d1ac'
  UNION ALL
  SELECT 10, 'd4_appointments_unchanged',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      WHERE c.relname = 'appointments' AND c.relrowsecurity AND NOT c.relforcerowsecurity
        AND (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) = 3
    ) AND (
      SELECT md5(COALESCE(string_agg(
        policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
        '|' ORDER BY policyname
      ), ''))
      FROM pg_policies WHERE schemaname = 'public' AND tablename = 'appointments'
    ) = '84042bfc69a86216b8f7537a738a4357'
    THEN 'PASS' ELSE 'BLOCKED' END,
    'D4 appointments hash=84042bfc69a86216b8f7537a738a4357'
  UNION ALL
  SELECT 11, 'other_3_tables_rls_off_zero_policies_pkg_a_intact',
    CASE WHEN (
      SELECT count(*) FROM other3 o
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
    ) = 3 THEN 'PASS' ELSE 'BLOCKED' END,
    'confirms zero changes to integration_settings/documents/communications'
  UNION ALL
  SELECT 12, 'package_c_helpers_unchanged',
    CASE WHEN (
      SELECT count(*) FROM expected_helpers eh
      JOIN pg_proc p ON p.proname = eh.proname
      JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
      WHERE md5(p.prosrc) = eh.md5_hash
        AND p.prosecdef
        AND p.proconfig = ARRAY['search_path=public, pg_temp']
        AND NOT has_function_privilege('public', p.oid, 'EXECUTE')
        AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
    ) = 4 THEN 'PASS' ELSE 'BLOCKED' END,
    'all 4 Package C helper md5 hashes unchanged'
  UNION ALL
  SELECT 13, 'triggers_and_realtime_unchanged',
    CASE WHEN (
      SELECT count(*) FROM pg_trigger tg
      JOIN pg_class c ON c.oid = tg.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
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
-- SECTION 2: RESULTING HASHES & POLICY SNAPSHOT (COMPARE TO PREFLIGHT!)
-- ----------------------------------------------------------------------------
SELECT jsonb_build_object(
  'captured_at_utc', now(),
  'quotes_row_count_only', (SELECT count(*) FROM public.quotes),
  'quotes_relacl_rls', (
    SELECT jsonb_build_object('relacl', c.relacl::text, 'rls', c.relrowsecurity, 'rls_forced', c.relforcerowsecurity, 'policies', (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid))
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public' WHERE c.relname = 'quotes'
  ),
  'quotes_policies', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'policyname', policyname, 'cmd', cmd, 'roles', roles, 'permissive', permissive,
      'qual', qual, 'with_check', with_check
    ) ORDER BY policyname), '[]'::jsonb)
    FROM pg_policies WHERE schemaname = 'public' AND tablename = 'quotes'
  ),
  'quotes_policies_hash', (
    SELECT md5(COALESCE(string_agg(
      policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
      '|' ORDER BY policyname
    ), ''))
    FROM pg_policies WHERE schemaname = 'public' AND tablename = 'quotes'
  ),
  'd1_inventory_policies_hash', (
    SELECT md5(COALESCE(string_agg(
      policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
      '|' ORDER BY policyname
    ), ''))
    FROM pg_policies WHERE schemaname = 'public' AND tablename = 'inventory'
  ),
  'd3_clients_policies_hash', (
    SELECT md5(COALESCE(string_agg(
      policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
      '|' ORDER BY policyname
    ), ''))
    FROM pg_policies WHERE schemaname = 'public' AND tablename = 'clients'
  ),
  'd4_appointments_policies_hash', (
    SELECT md5(COALESCE(string_agg(
      policyname || ':' || cmd || ':' || roles::text || ':' || permissive || ':' || COALESCE(qual, '') || ':' || COALESCE(with_check, ''),
      '|' ORDER BY policyname
    ), ''))
    FROM pg_policies WHERE schemaname = 'public' AND tablename = 'appointments'
  ),
  'other_3_tables_acl_rls_hash', (
    SELECT md5(COALESCE(string_agg(
      c.relname || ':' || COALESCE(c.relacl::text, '') || ':' || c.relrowsecurity::text || ':'
        || c.relforcerowsecurity::text || ':' || (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid)::text,
      '|' ORDER BY c.relname
    ), ''))
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
    WHERE c.relname IN ('integration_settings','documents','communications')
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
) AS d2_postflight_snapshot;
