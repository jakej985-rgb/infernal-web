-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-A-preflight-readonly.sql
-- Purpose: Metadata-only pre-execution assertion checks for
--          docs/sql/proposed-production-rls/A-seven-table-privilege-containment.sql
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
--
-- Safety guarantees:
--   * Pure SELECT statements against PostgreSQL catalogs & information_schema.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero policy/RLS changes.
--   * Zero business-row reads, zero aggregate business-row counts.
--   * Zero secret or credential reads.
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
--
-- Expected usage (ONLY after separate explicit authorization):
--   1. Confirm target project ref is EXACTLY `nmrnbwnyivxktbjukspu`.
--   2. Run inside a read-only session (`BEGIN READ ONLY;`).
--   3. Confirm Section 1 returns `overall_verdict = 'PASS'` before proceeding.
--   4. Save Section 2–7 output as the pre-change privilege snapshot.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH target_tables(table_name) AS (
  VALUES
    ('inventory'),
    ('quotes'),
    ('clients'),
    ('appointments'),
    ('integration_settings'),
    ('documents'),
    ('communications')
),
tbl_state AS (
  SELECT
    tt.table_name,
    c.oid,
    c.relkind,
    pg_get_userbyid(c.relowner) AS owner,
    c.relrowsecurity AS rls_enabled,
    c.relforcerowsecurity AS rls_forced,
    c.relacl::text AS relacl,
    COALESCE((SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid), 0) AS policy_count,
    EXISTS (
      SELECT 1 FROM pg_publication_tables pt
      WHERE pt.pubname = 'supabase_realtime'
        AND pt.schemaname = 'public'
        AND pt.tablename = tt.table_name
    ) AS in_supabase_realtime,
    (
      SELECT count(*)
      FROM pg_attribute a
      WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
    ) AS explicit_col_acl_count
  FROM target_tables tt
  LEFT JOIN pg_namespace n ON n.nspname = 'public'
  LEFT JOIN pg_class c ON c.relnamespace = n.oid AND c.relname = tt.table_name
),
trigger_state AS (
  SELECT
    p.proname,
    pg_get_userbyid(p.proowner) AS func_owner,
    p.prosecdef AS is_secdef,
    p.proconfig AS search_path_config,
    has_function_privilege('postgres', p.oid, 'EXECUTE') AS pg_exec,
    EXISTS (
      SELECT 1 FROM pg_trigger tg
      WHERE tg.tgfoid = p.oid AND NOT tg.tgisinternal AND tg.tgenabled = 'O'
    ) AS has_enabled_trigger
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname IN ('on_client_changes', 'on_appointment_changes', 'on_communication_created')
),
unexpected_memberships AS (
  SELECT count(*) AS cnt
  FROM pg_auth_members m
  JOIN pg_roles member_r ON member_r.oid = m.member
  JOIN pg_roles granted_r ON granted_r.oid = m.roleid
  WHERE member_r.rolname IN ('anon', 'authenticated')
     OR (member_r.rolname = 'authenticator' AND member_r.rolinherit)
),
checks AS (
  SELECT 1 AS ord, 'pg_major_version_17' AS check_name,
    CASE WHEN current_setting('server_version_num')::int / 10000 = 17 THEN 'PASS' ELSE 'BLOCKED' END AS status,
    current_setting('server_version') AS detail
  UNION ALL
  SELECT 2, 'executor_can_manage_grants_as_postgres',
    CASE WHEN pg_has_role(current_user, 'postgres', 'MEMBER') THEN 'PASS' ELSE 'BLOCKED' END,
    'current_user=' || current_user
  UNION ALL
  SELECT 3, 'public_schema_present',
    CASE WHEN EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'public') THEN 'PASS' ELSE 'BLOCKED' END,
    'schema=public'
  UNION ALL
  SELECT 4, 'required_roles_present',
    CASE WHEN (
      SELECT count(*) FROM pg_roles
      WHERE rolname IN ('anon', 'authenticated', 'service_role', 'authenticator', 'postgres')
    ) = 5 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected 5 roles: anon, authenticated, service_role, authenticator, postgres'
  UNION ALL
  SELECT 5, 'all_7_target_tables_exist_as_base_tables',
    CASE WHEN (SELECT count(*) FROM tbl_state WHERE oid IS NOT NULL AND relkind = 'r') = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    COALESCE((SELECT string_agg(table_name, ',') FROM tbl_state WHERE oid IS NULL OR relkind <> 'r'), 'all 7 present')
  UNION ALL
  SELECT 6, 'all_7_owned_by_postgres',
    CASE WHEN (SELECT count(*) FROM tbl_state WHERE owner = 'postgres') = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    COALESCE((SELECT string_agg(table_name || ':' || COALESCE(owner, 'MISSING'), ',') FROM tbl_state WHERE owner IS DISTINCT FROM 'postgres'), 'all owned by postgres')
  UNION ALL
  SELECT 7, 'all_7_rls_disabled_and_zero_policies',
    CASE WHEN (
      SELECT count(*) FROM tbl_state
      WHERE oid IS NOT NULL AND NOT rls_enabled AND NOT rls_forced AND policy_count = 0
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    COALESCE((SELECT string_agg(table_name || '(rls=' || rls_enabled || ',pol=' || policy_count || ')', ',') FROM tbl_state WHERE oid IS NOT NULL AND (rls_enabled OR rls_forced OR policy_count > 0)), 'all 7 rls=false, policies=0')
  UNION ALL
  SELECT 8, 'no_unexpected_role_inheritance_for_anon_auth',
    CASE WHEN (SELECT cnt FROM unexpected_memberships) = 0 THEN 'PASS' ELSE 'BLOCKED' END,
    'unexpected_membership_count=' || (SELECT cnt FROM unexpected_memberships)::text
  UNION ALL
  SELECT 9, 'expected_3_triggers_active_and_owned_by_postgres',
    CASE WHEN (
      SELECT count(*) FROM trigger_state
      WHERE func_owner = 'postgres' AND is_secdef AND pg_exec AND has_enabled_trigger
    ) = 3 THEN 'PASS' ELSE 'BLOCKED' END,
    'matching_triggers=' || (SELECT count(*) FROM trigger_state WHERE func_owner = 'postgres' AND is_secdef AND pg_exec AND has_enabled_trigger)::text
  UNION ALL
  SELECT 10, 'function_base_url_helper_present_pg_exec',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND p.proname = 'function_base_url'
        AND pg_get_userbyid(p.proowner) = 'postgres'
        AND has_function_privilege('postgres', p.oid, 'EXECUTE')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'checks public.function_base_url owner=postgres & postgres EXECUTE'
  UNION ALL
  SELECT 11, 'no_explicit_column_acl_drift_warning',
    CASE WHEN COALESCE((SELECT sum(explicit_col_acl_count) FROM tbl_state), 0) = 0 THEN 'PASS' ELSE 'WARN' END,
    'explicit_attacl_columns=' || COALESCE((SELECT sum(explicit_col_acl_count) FROM tbl_state), 0)::text || ' (REVOKE ALL ON TABLE clears these too, verify postflight)'
  UNION ALL
  SELECT 12, 'default_acl_future_tables_warning',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_default_acl d
      JOIN pg_namespace n ON n.oid = d.defaclnamespace
      WHERE n.nspname = 'public' AND d.defaclobjtype = 'r'
        AND (d.defaclacl::text LIKE '%anon=%' OR d.defaclacl::text LIKE '%authenticated=%' OR d.defaclacl::text LIKE '{=%' OR d.defaclacl::text LIKE '%,=%')
    ) THEN 'WARN' ELSE 'PASS' END,
    'pg_default_acl grants anon/authenticated on FUTURE tables created in public (does not revert Package A on existing 7 tables)'
  UNION ALL
  SELECT 13, 'pre_change_anon_or_excess_auth_grants_present',
    CASE WHEN EXISTS (
      SELECT 1 FROM tbl_state ts
      WHERE ts.oid IS NOT NULL AND (
        has_table_privilege('anon', ts.oid, 'SELECT')
        OR has_table_privilege('authenticated', ts.oid, 'DELETE')
        OR has_table_privilege('authenticated', ts.oid, 'TRUNCATE')
        OR has_table_privilege('authenticated', ts.oid, 'REFERENCES')
        OR has_table_privilege('authenticated', ts.oid, 'TRIGGER')
        OR has_table_privilege('authenticated', ts.oid, 'MAINTAIN')
        OR (ts.table_name = 'integration_settings' AND (
          has_table_privilege('authenticated', ts.oid, 'INSERT')
          OR has_table_privilege('authenticated', ts.oid, 'UPDATE')
        ))
      )
    ) THEN 'PASS' ELSE 'WARN' END,
    'WARN means privileges already appear contained; inspect Section 3 before running Package A'
  UNION ALL
  SELECT 14, 'no_views_referencing_target_tables',
    CASE WHEN NOT EXISTS (
      SELECT 1
      FROM pg_rewrite r
      JOIN pg_class vc ON vc.oid = r.ev_class AND vc.relkind IN ('v', 'm')
      JOIN pg_depend d ON d.objid = r.oid AND d.deptype = 'n'
      JOIN pg_class tc ON tc.oid = d.refobjid
      JOIN pg_namespace tn ON tn.oid = tc.relnamespace AND tn.nspname = 'public'
      WHERE tc.relname IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
        AND vc.oid <> tc.oid
    ) THEN 'PASS' ELSE 'WARN' END,
    'views/matviews referencing target tables should be reviewed for owner-privilege bypass'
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
-- SECTION 2: TARGET TABLE STATE & RLS SNAPSHOT
-- ----------------------------------------------------------------------------
SELECT
  c.relname AS table_name,
  pg_get_userbyid(c.relowner) AS owner,
  c.relkind::text AS relkind,
  c.relrowsecurity AS rls_enabled,
  c.relforcerowsecurity AS rls_forced,
  c.relreplident::text AS replica_identity,
  (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count,
  EXISTS (
    SELECT 1 FROM pg_publication_tables pt
    WHERE pt.pubname = 'supabase_realtime' AND pt.schemaname = 'public' AND pt.tablename = c.relname
  ) AS in_supabase_realtime,
  c.relacl::text AS relacl
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
WHERE c.relname IN (
  'inventory', 'quotes', 'clients', 'appointments',
  'integration_settings', 'documents', 'communications'
)
ORDER BY c.relname;

-- ----------------------------------------------------------------------------
-- SECTION 3: TABLE PRIVILEGES SNAPSHOT (information_schema + PG 17 MAINTAIN)
-- ----------------------------------------------------------------------------
SELECT
  table_name,
  grantee,
  string_agg(privilege_type, ',' ORDER BY privilege_type) AS sql_table_privileges,
  bool_or(is_grantable = 'YES') AS any_grantable
FROM information_schema.table_privileges
WHERE table_schema = 'public'
  AND table_name IN (
    'inventory', 'quotes', 'clients', 'appointments',
    'integration_settings', 'documents', 'communications'
  )
GROUP BY table_name, grantee
ORDER BY table_name, grantee;

SELECT
  c.relname AS table_name,
  r.rolname AS role_name,
  has_table_privilege(r.rolname, c.oid, 'SELECT') AS sel,
  has_table_privilege(r.rolname, c.oid, 'INSERT') AS ins,
  has_table_privilege(r.rolname, c.oid, 'UPDATE') AS upd,
  has_table_privilege(r.rolname, c.oid, 'DELETE') AS del,
  has_table_privilege(r.rolname, c.oid, 'TRUNCATE') AS trunc,
  has_table_privilege(r.rolname, c.oid, 'REFERENCES') AS ref,
  has_table_privilege(r.rolname, c.oid, 'TRIGGER') AS trig,
  has_table_privilege(r.rolname, c.oid, 'MAINTAIN') AS maint,
  (c.relacl::text LIKE '{=%' OR c.relacl::text LIKE '%,=%') AS has_public_ace
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
CROSS JOIN (
  VALUES ('anon'), ('authenticated'), ('service_role'), ('postgres')
) AS r(rolname)
WHERE c.relname IN (
  'inventory', 'quotes', 'clients', 'appointments',
  'integration_settings', 'documents', 'communications'
)
ORDER BY c.relname, r.rolname;

-- ----------------------------------------------------------------------------
-- SECTION 4: COLUMN PRIVILEGES SNAPSHOT (COUNTS + EXPLICIT attacl ONLY)
-- ----------------------------------------------------------------------------
SELECT
  table_name,
  grantee,
  count(*) AS col_grant_rows,
  string_agg(DISTINCT privilege_type, ',' ORDER BY privilege_type) AS privs
FROM information_schema.column_privileges
WHERE table_schema = 'public'
  AND table_name IN (
    'inventory', 'quotes', 'clients', 'appointments',
    'integration_settings', 'documents', 'communications'
  )
GROUP BY table_name, grantee
ORDER BY table_name, grantee;

SELECT
  c.relname AS table_name,
  count(a.attnum) FILTER (WHERE a.attacl IS NOT NULL) AS explicit_attacl_cols,
  array_agg(DISTINCT a.attacl::text) FILTER (WHERE a.attacl IS NOT NULL) AS distinct_attacls
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
WHERE c.relname IN (
  'inventory', 'quotes', 'clients', 'appointments',
  'integration_settings', 'documents', 'communications'
)
GROUP BY c.relname
ORDER BY c.relname;

-- ----------------------------------------------------------------------------
-- SECTION 5: ROLE MEMBERSHIP & DEFAULT PRIVILEGES
-- ----------------------------------------------------------------------------
SELECT
  member_r.rolname AS member_role,
  granted_r.rolname AS granted_role,
  m.inherit_option,
  m.set_option,
  m.admin_option
FROM pg_auth_members m
JOIN pg_roles member_r ON member_r.oid = m.member
JOIN pg_roles granted_r ON granted_r.oid = m.roleid
WHERE member_r.rolname IN ('anon', 'authenticated', 'service_role', 'authenticator', 'postgres')
   OR granted_r.rolname IN ('anon', 'authenticated', 'service_role', 'authenticator', 'postgres')
ORDER BY member_r.rolname, granted_r.rolname;

SELECT
  pg_get_userbyid(d.defaclrole) AS defacl_role,
  COALESCE(n.nspname, '<all>') AS schema_name,
  d.defaclobjtype::text AS obj_type,
  d.defaclacl::text AS defaclacl
FROM pg_default_acl d
LEFT JOIN pg_namespace n ON n.oid = d.defaclnamespace
WHERE n.nspname = 'public' OR d.defaclnamespace = 0
ORDER BY 1, 2, 3;

-- ----------------------------------------------------------------------------
-- SECTION 6: TRIGGER & HELPER FUNCTION OWNERSHIP / EXECUTE PRIVILEGES
-- ----------------------------------------------------------------------------
SELECT
  c.relname AS table_name,
  tg.tgname AS trigger_name,
  tg.tgenabled::text AS enabled_flag,
  p.proname AS func_name,
  pg_get_userbyid(p.proowner) AS func_owner,
  p.prosecdef AS is_security_definer,
  p.proconfig AS search_path_config,
  has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') AS sr_exec,
  has_function_privilege('postgres', p.oid, 'EXECUTE') AS pg_exec
FROM pg_trigger tg
JOIN pg_class c ON c.oid = tg.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
JOIN pg_proc p ON p.oid = tg.tgfoid
WHERE NOT tg.tgisinternal
  AND c.relname IN (
    'inventory', 'quotes', 'clients', 'appointments',
    'integration_settings', 'documents', 'communications'
  )
ORDER BY c.relname, tg.tgname;

SELECT
  p.proname AS func_name,
  pg_get_userbyid(p.proowner) AS func_owner,
  p.prosecdef AS is_security_definer,
  p.proconfig AS search_path_config,
  has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') AS sr_exec,
  has_function_privilege('postgres', p.oid, 'EXECUTE') AS pg_exec
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
WHERE p.proname IN ('function_base_url', 'current_org_id', 'is_org_admin', 'is_platform_admin')
ORDER BY p.proname;
