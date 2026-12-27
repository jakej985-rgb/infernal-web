-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D2-preflight-readonly.sql
-- Purpose: Metadata-only & aggregate-only pre-execution checks for
--          docs/sql/proposed-production-rls/D2-quotes-rls.sql (Model Q-B)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
--
-- Safety guarantees:
--   * Pure SELECT statements against PostgreSQL catalogs & aggregate counts.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero RLS/policy changes.
--   * Zero quote contents, client PII, financials, IDs, org IDs, or secrets.
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: PRE-EXECUTION ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH qt AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner,
         c.relrowsecurity AS rls_enabled,
         c.relforcerowsecurity AS rls_forced,
         c.relacl::text AS relacl,
         (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
  WHERE c.relname = 'quotes' AND c.relkind = 'r'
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
other3(table_name, expect_auth_dml) AS (
  VALUES
    ('integration_settings', false),
    ('documents', true),
    ('communications', true)
),
qt_agg AS (
  SELECT
    count(*) AS total_rows,
    count(*) FILTER (WHERE org_id IS NULL OR btrim(org_id) = '') AS bad_org,
    count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.organizations o WHERE o.id = quotes.org_id)) AS orphan_org,
    count(*) FILTER (WHERE artist_id IS NULL OR btrim(artist_id) = '') AS bad_artist,
    count(*) FILTER (WHERE artist_id = 'default-artist-uuid') AS placeholder_artist,
    count(*) FILTER (WHERE artist_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') AS non_lc_uuid_artist,
    count(*) FILTER (WHERE client_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.id = quotes.client_id AND c.org_id = quotes.org_id)) AS bad_client_fk,
    count(*) FILTER (WHERE EXISTS (SELECT 1 FROM public.users u WHERE u.id = quotes.artist_id AND lower(btrim(u.role)) = 'su')
                     AND NOT EXISTS (SELECT 1 FROM public.users a WHERE a.org_id = quotes.org_id AND NOT COALESCE(a.is_deleted, false) AND lower(btrim(a.role)) = 'admin')) AS su_no_admin_quotes
  FROM public.quotes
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
  SELECT 3, 'quotes_exists_owned_by_postgres_expected_cols',
    CASE WHEN EXISTS (SELECT 1 FROM qt WHERE owner = 'postgres')
          AND (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'quotes') = 26
          AND (
            SELECT count(*) FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = 'quotes'
              AND (
                (column_name = 'id' AND data_type = 'text' AND is_nullable = 'NO')
                OR (column_name = 'org_id' AND data_type = 'text' AND is_nullable = 'NO')
                OR (column_name = 'client_id' AND data_type = 'text' AND is_nullable = 'YES')
                OR (column_name = 'artist_id' AND data_type = 'text' AND is_nullable = 'NO')
                OR (column_name = 'is_deleted' AND data_type = 'boolean' AND is_nullable = 'NO')
                OR (column_name = 'created_at' AND data_type = 'timestamp with time zone' AND is_nullable = 'NO')
              )
          ) = 6
      THEN 'PASS' ELSE 'BLOCKED' END,
    'requires public.quotes owned by postgres, 26 cols, artist_id(text NN), org_id(text NN)'
  UNION ALL
  SELECT 4, 'quotes_rls_off_and_zero_existing_policies',
    CASE WHEN EXISTS (SELECT 1 FROM qt WHERE NOT rls_enabled AND NOT rls_forced AND policy_count = 0)
      THEN 'PASS' ELSE 'BLOCKED' END,
    'expected relrowsecurity=false, relforcerowsecurity=false, policy_count=0'
  UNION ALL
  SELECT 5, 'quotes_package_a_grants_intact',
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
  SELECT 8, 'd3_clients_rls_and_3_policies_intact',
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
  SELECT 9, 'd4_appointments_rls_and_3_policies_intact',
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
  SELECT 10, 'other_3_tables_package_a_and_rls_off_intact',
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
    'verifies integration_settings/documents/communications untouched'
  UNION ALL
  SELECT 11, 'quotes_aggregate_key_integrity',
    CASE WHEN EXISTS (
      SELECT 1 FROM qt_agg
      WHERE bad_org = 0 AND orphan_org = 0 AND bad_artist = 0
        AND placeholder_artist = 0 AND non_lc_uuid_artist = 0 AND bad_client_fk = 0
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'zero NULL/blank/orphan org, zero non-lowercase-UUID/placeholder artist_id, zero bad client_id'
  UNION ALL
  SELECT 12, 'quotes_zero_triggers_in_realtime_zero_views_zero_funcs',
    CASE WHEN (SELECT count(*) FROM pg_trigger tg JOIN qt ON tg.tgrelid = qt.oid WHERE NOT tg.tgisinternal) = 0
      AND EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'quotes')
      AND NOT EXISTS (
        SELECT 1 FROM pg_rewrite r JOIN pg_class vc ON vc.oid = r.ev_class AND vc.relkind IN ('v','m')
        JOIN pg_depend d ON d.objid = r.oid AND d.deptype = 'n'
        JOIN pg_class tc ON tc.oid = d.refobjid JOIN pg_namespace tn ON tn.oid = tc.relnamespace AND tn.nspname = 'public'
        WHERE tc.relname = 'quotes' AND vc.oid <> tc.oid
      )
      AND NOT EXISTS (
        SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
        WHERE p.prosrc ~* '\mquotes\M'
      ) THEN 'PASS' ELSE 'BLOCKED' END,
    '0 triggers on quotes, in supabase_realtime, 0 dependent views, 0 referencing funcs'
  UNION ALL
  SELECT 13, 'no_unexpected_role_inheritance',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM pg_auth_members m JOIN pg_roles mr ON mr.oid = m.member
      WHERE mr.rolname IN ('anon', 'authenticated')
         OR (mr.rolname = 'authenticator' AND mr.rolinherit)
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'zero unexpected memberships'
  UNION ALL
  SELECT 14, 'no_active_owner_role_rows_on_users',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM public.users
      WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'owner'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'aggregate existence check only — zero rows/IDs returned'
  UNION ALL
  SELECT 15, 'origin_main_rc_default_artist_uuid_prereq',
    'WARN',
    'CRITICAL PREREQ: promote origin/nightly (>= a1ebf164) -> rc -> main before applying D2; origin/main & rc still emit default-artist-uuid'
  UNION ALL
  SELECT 16, 'su_owned_quotes_without_org_admin_note',
    'WARN',
    'su_no_admin_quotes=' || (SELECT su_no_admin_quotes::text FROM qt_agg)
      || ' — inaccessible to authenticated users under Q-B (service_role only)'
  UNION ALL
  SELECT 17, 'missing_composite_artist_and_client_fks_note',
    'WARN',
    'quotes.artist_id has no FK to users; quotes_client_id_fkey is single-col (Package F deferred)'
  UNION ALL
  SELECT 18, 'd2_header_comment_drift_note',
    'WARN',
    'D2 header lines 4-5 say PROPOSED/NOT AUTHORIZED; Q-B APPROVED'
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
  'quotes_row_count_only', (SELECT count(*) FROM public.quotes),
  'quotes_relacl_rls', (
    SELECT jsonb_build_object('relacl', c.relacl::text, 'rls', c.relrowsecurity, 'rls_forced', c.relforcerowsecurity, 'policies', (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid))
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public' WHERE c.relname = 'quotes'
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
) AS d2_preflight_snapshot;
