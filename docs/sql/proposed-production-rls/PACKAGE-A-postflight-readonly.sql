-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-A-postflight-readonly.sql
-- Purpose: Metadata-only post-execution verification for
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
-- IMPORTANT SECURITY REMINDER:
--   A `PASS` verdict here confirms Package A privilege containment ONLY:
--     * PUBLIC and anon have ZERO table/column privileges on all 7 tables.
--     * authenticated has ONLY SELECT/INSERT/UPDATE on 6 tables and SELECT on
--       integration_settings (zero DELETE/TRUNCATE/REFERENCES/TRIGGER/MAINTAIN).
--     * service_role and postgres retain all privileges; triggers remain active.
--   A `PASS` verdict does NOT mean authenticated cross-tenant isolation is
--   active! RLS remains OFF until Packages C + D1..D7 are executed.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- SECTION 1: POST-CHANGE ASSERTIONS & OVERALL VERDICT (PASS / BLOCKED)
-- ----------------------------------------------------------------------------
WITH target_tables(table_name, expect_auth_dml) AS (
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
    ) AS in_supabase_realtime
  FROM target_tables tt
  LEFT JOIN pg_namespace n ON n.nspname = 'public'
  LEFT JOIN pg_class c ON c.relnamespace = n.oid AND c.relname = tt.table_name
),
checks AS (
  SELECT 1 AS ord, 'all_7_tables_present_and_owned_by_postgres' AS check_name,
    CASE WHEN (SELECT count(*) FROM tbl_state WHERE oid IS NOT NULL AND owner = 'postgres') = 7
      THEN 'PASS' ELSE 'BLOCKED' END AS status,
    'expected 7 tables owned by postgres' AS detail
  UNION ALL
  SELECT 2, 'zero_public_or_anon_table_privileges_info_schema',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM information_schema.table_privileges
      WHERE table_schema = 'public'
        AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
        AND grantee IN ('PUBLIC', 'anon')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'info_schema_rows=' || (
      SELECT count(*) FROM information_schema.table_privileges
      WHERE table_schema = 'public'
        AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
        AND grantee IN ('PUBLIC', 'anon')
    )::text
  UNION ALL
  SELECT 3, 'zero_public_or_anon_effective_table_privs_all_8_pg17',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM tbl_state ts
      WHERE ts.oid IS NOT NULL AND (
        ts.relacl LIKE '{=%' OR ts.relacl LIKE '%,=%'
        OR ts.relacl LIKE '%anon=%'
        OR has_table_privilege('anon', ts.oid, 'SELECT')
        OR has_table_privilege('anon', ts.oid, 'INSERT')
        OR has_table_privilege('anon', ts.oid, 'UPDATE')
        OR has_table_privilege('anon', ts.oid, 'DELETE')
        OR has_table_privilege('anon', ts.oid, 'TRUNCATE')
        OR has_table_privilege('anon', ts.oid, 'REFERENCES')
        OR has_table_privilege('anon', ts.oid, 'TRIGGER')
        OR has_table_privilege('anon', ts.oid, 'MAINTAIN')
      )
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'checks relacl (no PUBLIC or anon ACE) + all 8 PG 17 privileges incl. MAINTAIN'
  UNION ALL
  SELECT 4, 'zero_public_or_anon_column_privileges',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM information_schema.column_privileges
      WHERE table_schema = 'public'
        AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
        AND grantee IN ('PUBLIC', 'anon')
    ) AND NOT EXISTS (
      SELECT 1 FROM tbl_state ts
      JOIN pg_attribute a ON a.attrelid = ts.oid AND a.attnum > 0 AND NOT a.attisdropped
      WHERE a.attacl IS NOT NULL
        AND (a.attacl::text LIKE '{=%' OR a.attacl::text LIKE '%,=%' OR a.attacl::text LIKE '%anon=%')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'checks information_schema.column_privileges AND pg_attribute.attacl'
  UNION ALL
  SELECT 5, 'authenticated_exact_privs_on_6_dml_tables',
    CASE WHEN (
      SELECT count(*) FROM tbl_state ts
      WHERE ts.expect_auth_dml AND ts.oid IS NOT NULL
        AND has_table_privilege('authenticated', ts.oid, 'SELECT')
        AND has_table_privilege('authenticated', ts.oid, 'INSERT')
        AND has_table_privilege('authenticated', ts.oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', ts.oid, 'DELETE')
        AND NOT has_table_privilege('authenticated', ts.oid, 'TRUNCATE')
        AND NOT has_table_privilege('authenticated', ts.oid, 'REFERENCES')
        AND NOT has_table_privilege('authenticated', ts.oid, 'TRIGGER')
        AND NOT has_table_privilege('authenticated', ts.oid, 'MAINTAIN')
    ) = 6 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected SELECT,INSERT,UPDATE only (zero DELETE/TRUNCATE/REFERENCES/TRIGGER/MAINTAIN)'
  UNION ALL
  SELECT 6, 'authenticated_select_only_on_integration_settings',
    CASE WHEN EXISTS (
      SELECT 1 FROM tbl_state ts
      WHERE ts.table_name = 'integration_settings' AND ts.oid IS NOT NULL
        AND has_table_privilege('authenticated', ts.oid, 'SELECT')
        AND NOT has_table_privilege('authenticated', ts.oid, 'INSERT')
        AND NOT has_table_privilege('authenticated', ts.oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', ts.oid, 'DELETE')
        AND NOT has_table_privilege('authenticated', ts.oid, 'TRUNCATE')
        AND NOT has_table_privilege('authenticated', ts.oid, 'REFERENCES')
        AND NOT has_table_privilege('authenticated', ts.oid, 'TRIGGER')
        AND NOT has_table_privilege('authenticated', ts.oid, 'MAINTAIN')
    ) AND NOT EXISTS (
      SELECT 1 FROM information_schema.column_privileges
      WHERE table_schema = 'public'
        AND table_name = 'integration_settings'
        AND grantee = 'authenticated'
        AND privilege_type <> 'SELECT'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'expected SELECT only (smtp_password SELECT remains until Package B!)'
  UNION ALL
  SELECT 7, 'authenticated_no_explicit_attacl_surprises',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM tbl_state ts
      JOIN pg_attribute a ON a.attrelid = ts.oid AND a.attnum > 0 AND NOT a.attisdropped
      WHERE a.attacl IS NOT NULL AND a.attacl::text LIKE '%authenticated=%'
    ) AND NOT EXISTS (
      SELECT 1 FROM information_schema.column_privileges
      WHERE table_schema = 'public'
        AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
        AND grantee = 'authenticated'
        AND privilege_type = 'REFERENCES'
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'confirms no leftover explicit column-level grants on authenticated'
  UNION ALL
  SELECT 8, 'service_role_retains_all_8_pg17_privileges',
    CASE WHEN (
      SELECT count(*) FROM tbl_state ts
      WHERE ts.oid IS NOT NULL
        AND has_table_privilege('service_role', ts.oid, 'SELECT')
        AND has_table_privilege('service_role', ts.oid, 'INSERT')
        AND has_table_privilege('service_role', ts.oid, 'UPDATE')
        AND has_table_privilege('service_role', ts.oid, 'DELETE')
        AND has_table_privilege('service_role', ts.oid, 'TRUNCATE')
        AND has_table_privilege('service_role', ts.oid, 'REFERENCES')
        AND has_table_privilege('service_role', ts.oid, 'TRIGGER')
        AND has_table_privilege('service_role', ts.oid, 'MAINTAIN')
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected all 8 PG 17 privileges retained for service_role'
  UNION ALL
  SELECT 9, 'postgres_retains_owner_and_grantable_privileges',
    CASE WHEN (
      SELECT count(*) FROM (
        SELECT table_name
        FROM information_schema.table_privileges
        WHERE table_schema = 'public'
          AND table_name IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
          AND grantee = 'postgres'
          AND is_grantable = 'YES'
        GROUP BY table_name
        HAVING count(DISTINCT privilege_type) = 7
      ) s
    ) = 7 AND (
      SELECT count(*) FROM tbl_state ts
      WHERE ts.oid IS NOT NULL AND has_table_privilege('postgres', ts.oid, 'MAINTAIN')
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected all 7 SQL grantable + MAINTAIN retained for owner postgres'
  UNION ALL
  SELECT 10, 'rls_unchanged_and_zero_accidental_policies',
    CASE WHEN (
      SELECT count(*) FROM tbl_state
      WHERE oid IS NOT NULL AND NOT rls_enabled AND NOT rls_forced AND policy_count = 0
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    'Package A must NOT change RLS; tenant isolation still requires Packages C + D1..D7'
  UNION ALL
  SELECT 11, 'triggers_and_realtime_publication_intact',
    CASE WHEN (
      SELECT count(*) FROM pg_trigger tg
      JOIN pg_class c ON c.oid = tg.tgrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
      JOIN pg_proc p ON p.oid = tg.tgfoid
      WHERE NOT tg.tgisinternal
        AND tg.tgenabled = 'O'
        AND pg_get_userbyid(p.proowner) = 'postgres'
        AND has_function_privilege('postgres', p.oid, 'EXECUTE')
        AND p.proname IN ('on_client_changes', 'on_appointment_changes', 'on_communication_created')
    ) = 3 AND (
      SELECT count(*) FROM tbl_state WHERE in_supabase_realtime
    ) = 7 THEN 'PASS' ELSE 'BLOCKED' END,
    'expected 3 enabled postgres-owned triggers and 7 tables in supabase_realtime'
  UNION ALL
  SELECT 12, 'no_unexpected_role_inheritance_for_anon_auth',
    CASE WHEN NOT EXISTS (
      SELECT 1 FROM pg_auth_members m
      JOIN pg_roles member_r ON member_r.oid = m.member
      WHERE member_r.rolname IN ('anon', 'authenticated')
         OR (member_r.rolname = 'authenticator' AND member_r.rolinherit)
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'confirms anon/authenticated inherit no privileges from other roles'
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
-- SECTION 2: RESULTING TABLE PRIVILEGES (information_schema + PG 17 MAINTAIN)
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
  has_table_privilege(r.rolname, c.oid, 'MAINTAIN') AS maint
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
-- SECTION 3: RESULTING COLUMN PRIVILEGES SUMMARY (ZERO BUSINESS ROWS)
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
  count(a.attnum) FILTER (WHERE a.attacl IS NOT NULL) AS explicit_attacl_cols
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
-- SECTION 4: NOTE ON POSTGREST SCHEMA CACHE
-- ----------------------------------------------------------------------------
-- Regular PostgREST queries enforce PostgreSQL role grants dynamically on every
-- request. If OpenAPI / OPTIONS introspection metadata appears stale after
-- Package A, an operator may optionally issue `NOTIFY pgrst, 'reload schema';`
-- (separate lightweight command, not included in this read-only script).
