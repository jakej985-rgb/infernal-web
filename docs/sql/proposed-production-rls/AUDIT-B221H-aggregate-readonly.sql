-- ============================================================================
-- READ ONLY — AGGREGATE COUNTS ONLY — ZERO BUSINESS ROWS / ZERO PII / ZERO SECRETS
-- ============================================================================
-- Script:  AUDIT-B221H-aggregate-readonly.sql
-- Purpose: B2.21H production aggregate-only security audit & RLS migration
--          preflight for Packages C, D1–D7, and F.
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
--
-- Safety guarantees:
--   * Pure SELECT statements returning aggregate integer counts, booleans, or
--     PostgreSQL catalog metadata ONLY.
--   * Zero DDL, zero DML, zero GRANT/REVOKE, zero RLS/policy/function changes.
--   * Zero SELECT *, zero business rows, zero IDs, zero emails/names/phones.
--   * Zero raw role strings printed (unknown roles aggregated into 'unknown').
--   * Zero credential/token/password_hash reads (auth.users touches id ONLY).
--   * Safe UUID regex validation (never casts ::uuid — cannot abort on bad data).
--   * Safe inside `BEGIN READ ONLY; ... ROLLBACK;`.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- AUDIT M: METADATA BASELINE (Package A state, schema, FKs, helpers, views)
-- ----------------------------------------------------------------------------
SELECT jsonb_build_object(
  'captured_at_utc', now(),
  'db_name', current_database(),
  'executor_role', current_user,
  'pg_version', current_setting('server_version'),
  'pg_major', current_setting('server_version_num')::int / 10000,
  'target_tables', (
    SELECT jsonb_agg(jsonb_build_object(
      'table_name', c.relname,
      'owner', pg_get_userbyid(c.relowner),
      'rls_enabled', c.relrowsecurity,
      'rls_forced', c.relforcerowsecurity,
      'policy_count', (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid),
      'trigger_count', (SELECT count(*) FROM pg_trigger tg WHERE tg.tgrelid = c.oid AND NOT tg.tgisinternal),
      'relacl', c.relacl::text,
      'in_supabase_realtime', EXISTS (
        SELECT 1 FROM pg_publication_tables pt
        WHERE pt.pubname = 'supabase_realtime' AND pt.schemaname = 'public' AND pt.tablename = c.relname
      ),
      'anon_any_priv', (
        has_table_privilege('anon', c.oid, 'SELECT')
        OR has_table_privilege('anon', c.oid, 'INSERT')
        OR has_table_privilege('anon', c.oid, 'UPDATE')
        OR has_table_privilege('anon', c.oid, 'DELETE')
        OR has_table_privilege('anon', c.oid, 'TRUNCATE')
        OR has_table_privilege('anon', c.oid, 'REFERENCES')
        OR has_table_privilege('anon', c.oid, 'TRIGGER')
        OR has_table_privilege('anon', c.oid, 'MAINTAIN')
      ),
      'public_ace', (c.relacl::text LIKE '{=%' OR c.relacl::text LIKE '%,=%'),
      'auth_privs', concat_ws(',',
        CASE WHEN has_table_privilege('authenticated', c.oid, 'SELECT') THEN 'S' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'INSERT') THEN 'I' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'UPDATE') THEN 'U' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'DELETE') THEN 'D' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'TRUNCATE') THEN 'Tr' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'REFERENCES') THEN 'R' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'TRIGGER') THEN 'Tg' END,
        CASE WHEN has_table_privilege('authenticated', c.oid, 'MAINTAIN') THEN 'M' END
      ),
      'sr_all_8', (
        has_table_privilege('service_role', c.oid, 'SELECT')
        AND has_table_privilege('service_role', c.oid, 'INSERT')
        AND has_table_privilege('service_role', c.oid, 'UPDATE')
        AND has_table_privilege('service_role', c.oid, 'DELETE')
        AND has_table_privilege('service_role', c.oid, 'TRUNCATE')
        AND has_table_privilege('service_role', c.oid, 'REFERENCES')
        AND has_table_privilege('service_role', c.oid, 'TRIGGER')
        AND has_table_privilege('service_role', c.oid, 'MAINTAIN')
      )
    ) ORDER BY c.relname)
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
    WHERE c.relname IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
  ),
  'views_referencing_7', (
    SELECT COALESCE(jsonb_agg(DISTINCT vc.relname ORDER BY vc.relname), '[]'::jsonb)
    FROM pg_rewrite r
    JOIN pg_class vc ON vc.oid = r.ev_class AND vc.relkind IN ('v', 'm')
    JOIN pg_depend d ON d.objid = r.oid AND d.deptype = 'n'
    JOIN pg_class tc ON tc.oid = d.refobjid
    JOIN pg_namespace tn ON tn.oid = tc.relnamespace AND tn.nspname = 'public'
    WHERE tc.relname IN ('inventory','quotes','clients','appointments','integration_settings','documents','communications')
      AND vc.oid <> tc.oid
  ),
  'unexpected_role_memberships', (
    SELECT count(*)
    FROM pg_auth_members m
    JOIN pg_roles mr ON mr.oid = m.member
    WHERE mr.rolname IN ('anon', 'authenticated')
       OR (mr.rolname = 'authenticator' AND mr.rolinherit)
  ),
  'id_columns_schema', (
    SELECT jsonb_agg(jsonb_build_object(
      'table_name', table_name, 'column_name', column_name,
      'data_type', data_type, 'is_nullable', is_nullable
    ) ORDER BY table_name, column_name)
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND (
        (table_name = 'organizations' AND column_name = 'id')
        OR (table_name = 'users' AND column_name IN ('id', 'org_id', 'role', 'is_deleted'))
        OR (table_name = 'clients' AND column_name IN ('id', 'org_id'))
        OR (table_name = 'appointments' AND column_name IN ('id', 'org_id', 'client_id', 'artist_id'))
        OR (table_name = 'communications' AND column_name IN ('id', 'org_id', 'client_id'))
        OR (table_name = 'documents' AND column_name IN ('id', 'org_id', 'client_id', 'uploaded_by_user_id'))
        OR (table_name = 'inventory' AND column_name IN ('id', 'org_id'))
        OR (table_name = 'quotes' AND column_name IN ('id', 'org_id', 'client_id', 'artist_id'))
        OR (table_name = 'integration_settings' AND column_name IN ('org_id', 'smtp_password'))
      )
  ),
  'constraints_pk_uq_fk', (
    SELECT jsonb_agg(jsonb_build_object(
      'table_name', cl.relname,
      'constraint_name', con.conname,
      'type', con.contype::text,
      'definition', pg_get_constraintdef(con.oid),
      'on_delete', con.confdeltype::text,
      'on_update', con.confupdtype::text
    ) ORDER BY cl.relname, con.contype, con.conname)
    FROM pg_constraint con
    JOIN pg_class cl ON cl.oid = con.conrelid
    JOIN pg_namespace n ON n.oid = cl.relnamespace AND n.nspname = 'public'
    WHERE cl.relname IN ('organizations','users','clients','appointments','communications','documents','inventory','quotes','integration_settings')
      AND con.contype IN ('p', 'u', 'f')
  ),
  'helper_procs_check', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'proname', p.proname,
      'identity_args', pg_get_function_identity_arguments(p.oid),
      'return_type', pg_get_function_result(p.oid),
      'owner', pg_get_userbyid(p.proowner),
      'secdef', p.prosecdef,
      'search_path', p.proconfig,
      'public_exec', has_function_privilege('public', p.oid, 'EXECUTE'),
      'anon_exec', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'auth_exec', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'sr_exec', has_function_privilege('service_role', p.oid, 'EXECUTE')
    ) ORDER BY p.proname, pg_get_function_identity_arguments(p.oid)), '[]'::jsonb)
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
    WHERE p.proname IN (
      'current_shop_org_id', 'current_shop_admin_org_id',
      'is_shop_member', 'is_shop_admin', 'is_shop_privileged',
      'current_org_id', 'is_org_admin', 'is_platform_admin'
    )
  )
) AS audit_m_metadata;

-- ----------------------------------------------------------------------------
-- AUDIT A: LEGACY ROLE COUNTS (normalized buckets only — zero raw strings!)
-- ----------------------------------------------------------------------------
WITH classified AS (
  SELECT
    CASE
      WHEN role IS NULL THEN 'NULL'
      WHEN btrim(role) = '' THEN 'empty'
      WHEN lower(btrim(role)) = 'admin' THEN 'admin'
      WHEN lower(btrim(role)) = 'artist' THEN 'artist'
      WHEN lower(btrim(role)) = 'su' THEN 'su'
      WHEN lower(btrim(role)) = 'owner' THEN 'owner'
      ELSE 'unknown'
    END AS role_category,
    COALESCE(is_deleted, false) AS is_del,
    (role IS NOT NULL AND role <> lower(btrim(role))) AS non_canonical_format
  FROM public.users
),
buckets(ord, role_category) AS (
  VALUES (1,'admin'),(2,'artist'),(3,'su'),(4,'owner'),(5,'NULL'),(6,'empty'),(7,'unknown')
)
SELECT
  b.role_category,
  count(c.role_category) AS total_count,
  count(c.role_category) FILTER (WHERE NOT c.is_del) AS active_count,
  count(c.role_category) FILTER (WHERE c.is_del) AS soft_deleted_count,
  count(c.role_category) FILTER (WHERE c.non_canonical_format) AS non_canonical_format_count
FROM buckets b
LEFT JOIN classified c ON c.role_category = b.role_category
GROUP BY b.ord, b.role_category
ORDER BY b.ord;

-- ----------------------------------------------------------------------------
-- AUDIT B: IDENTIFIER COMPATIBILITY COUNTS (safe regex, zero IDs returned)
-- ----------------------------------------------------------------------------
WITH uuid_re AS (
  SELECT '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' AS pat
),
placeholders(val) AS (
  VALUES
    ('default-artist-uuid'), ('default-admin-uuid'), ('default-client-uuid'),
    ('default-user-uuid'), ('default-org-uuid'), ('tester'), ('test'),
    ('placeholder'), ('unknown'), ('none'), ('null'), ('n/a'),
    ('admin'), ('artist'), ('system'),
    ('00000000-0000-0000-0000-000000000000')
),
vals AS (
  SELECT 'organizations' AS tbl, 'id' AS col, id::text AS v FROM public.organizations
  UNION ALL SELECT 'users', 'id', id::text FROM public.users
  UNION ALL SELECT 'users', 'org_id', org_id::text FROM public.users
  UNION ALL SELECT 'clients', 'id', id::text FROM public.clients
  UNION ALL SELECT 'clients', 'org_id', org_id::text FROM public.clients
  UNION ALL SELECT 'appointments', 'id', id::text FROM public.appointments
  UNION ALL SELECT 'appointments', 'org_id', org_id::text FROM public.appointments
  UNION ALL SELECT 'appointments', 'client_id', client_id::text FROM public.appointments
  UNION ALL SELECT 'communications', 'id', id::text FROM public.communications
  UNION ALL SELECT 'communications', 'org_id', org_id::text FROM public.communications
  UNION ALL SELECT 'communications', 'client_id', client_id::text FROM public.communications
  UNION ALL SELECT 'documents', 'id', id::text FROM public.documents
  UNION ALL SELECT 'documents', 'org_id', org_id::text FROM public.documents
  UNION ALL SELECT 'documents', 'client_id', client_id::text FROM public.documents
  UNION ALL SELECT 'documents', 'uploaded_by_user_id', uploaded_by_user_id::text FROM public.documents
  UNION ALL SELECT 'inventory', 'id', id::text FROM public.inventory
  UNION ALL SELECT 'inventory', 'org_id', org_id::text FROM public.inventory
  UNION ALL SELECT 'quotes', 'id', id::text FROM public.quotes
  UNION ALL SELECT 'quotes', 'org_id', org_id::text FROM public.quotes
  UNION ALL SELECT 'quotes', 'client_id', client_id::text FROM public.quotes
  UNION ALL SELECT 'quotes', 'artist_id', artist_id::text FROM public.quotes
  UNION ALL SELECT 'integration_settings', 'org_id', org_id::text FROM public.integration_settings
),
cols(ord, tbl, col) AS (
  VALUES
    (1,'organizations','id'),
    (2,'users','id'),(3,'users','org_id'),
    (4,'clients','id'),(5,'clients','org_id'),
    (6,'appointments','id'),(7,'appointments','org_id'),(8,'appointments','client_id'),
    (9,'communications','id'),(10,'communications','org_id'),(11,'communications','client_id'),
    (12,'documents','id'),(13,'documents','org_id'),(14,'documents','client_id'),(15,'documents','uploaded_by_user_id'),
    (16,'inventory','id'),(17,'inventory','org_id'),
    (18,'quotes','id'),(19,'quotes','org_id'),(20,'quotes','client_id'),(21,'quotes','artist_id'),
    (22,'integration_settings','org_id')
)
SELECT
  cs.tbl AS table_name,
  cs.col AS column_name,
  count(v.tbl) AS total_rows,
  count(v.tbl) FILTER (WHERE v.v IS NULL) AS null_count,
  count(v.tbl) FILTER (WHERE v.v = '') AS empty_count,
  count(v.tbl) FILTER (WHERE v.v IS NOT NULL AND v.v <> '' AND btrim(v.v) = '') AS whitespace_only_count,
  count(v.tbl) FILTER (WHERE v.v IS NOT NULL AND v.v ~* (SELECT pat FROM uuid_re)) AS uuid_valid_count,
  count(v.tbl) FILTER (WHERE v.v IS NOT NULL AND v.v !~* (SELECT pat FROM uuid_re)) AS non_uuid_count,
  count(v.tbl) FILTER (
    WHERE v.v IS NOT NULL AND (
      lower(btrim(v.v)) IN (SELECT val FROM placeholders)
      OR lower(btrim(v.v)) LIKE 'default-%'
      OR lower(btrim(v.v)) LIKE 'placeholder%'
      OR lower(btrim(v.v)) LIKE 'test-%'
    )
  ) AS placeholder_count
FROM cols cs
LEFT JOIN vals v ON v.tbl = cs.tbl AND v.col = cs.col
GROUP BY cs.ord, cs.tbl, cs.col
ORDER BY cs.ord;

-- ----------------------------------------------------------------------------
-- AUDIT C: FOREIGN-KEY & LOGICAL RELATIONSHIP INTEGRITY (counts only!)
-- ----------------------------------------------------------------------------
SELECT 'appointments.client_id -> clients(id)' AS relationship, true AS has_fk_constraint,
  count(*) AS total_child_rows,
  count(*) FILTER (WHERE a.client_id IS NULL) AS null_ref_count,
  count(*) FILTER (WHERE a.client_id IS NOT NULL AND c.id IS NULL) AS orphan_count,
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id IS DISTINCT FROM a.org_id) AS cross_org_mismatch_count
FROM public.appointments a LEFT JOIN public.clients c ON c.id = a.client_id
UNION ALL
SELECT 'communications.client_id -> clients(id)', true,
  count(*),
  count(*) FILTER (WHERE m.client_id IS NULL),
  count(*) FILTER (WHERE m.client_id IS NOT NULL AND c.id IS NULL),
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id IS DISTINCT FROM m.org_id)
FROM public.communications m LEFT JOIN public.clients c ON c.id = m.client_id
UNION ALL
SELECT 'documents.client_id -> clients(id)', true,
  count(*),
  count(*) FILTER (WHERE d.client_id IS NULL),
  count(*) FILTER (WHERE d.client_id IS NOT NULL AND c.id IS NULL),
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id IS DISTINCT FROM d.org_id)
FROM public.documents d LEFT JOIN public.clients c ON c.id = d.client_id
UNION ALL
SELECT 'quotes.client_id -> clients(id)', true,
  count(*),
  count(*) FILTER (WHERE q.client_id IS NULL),
  count(*) FILTER (WHERE q.client_id IS NOT NULL AND c.id IS NULL),
  count(*) FILTER (WHERE c.id IS NOT NULL AND c.org_id IS DISTINCT FROM q.org_id)
FROM public.quotes q LEFT JOIN public.clients c ON c.id = q.client_id
UNION ALL
SELECT 'quotes.artist_id -> users(id) [NO FK]', false,
  count(*),
  count(*) FILTER (WHERE q.artist_id IS NULL),
  count(*) FILTER (WHERE q.artist_id IS NOT NULL AND u.id IS NULL),
  count(*) FILTER (WHERE u.id IS NOT NULL AND u.org_id IS DISTINCT FROM q.org_id)
FROM public.quotes q LEFT JOIN public.users u ON u.id = q.artist_id
UNION ALL
SELECT 'documents.uploaded_by_user_id -> users(id) [NO FK]', false,
  count(*),
  count(*) FILTER (WHERE d.uploaded_by_user_id IS NULL),
  count(*) FILTER (WHERE d.uploaded_by_user_id IS NOT NULL AND u.id IS NULL),
  count(*) FILTER (WHERE u.id IS NOT NULL AND u.org_id IS DISTINCT FROM d.org_id)
FROM public.documents d LEFT JOIN public.users u ON u.id = d.uploaded_by_user_id
UNION ALL
SELECT 'users.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE u.org_id IS NULL),
  count(*) FILTER (WHERE u.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.users u LEFT JOIN public.organizations o ON o.id = u.org_id
UNION ALL
SELECT 'clients.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE c.org_id IS NULL),
  count(*) FILTER (WHERE c.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.clients c LEFT JOIN public.organizations o ON o.id = c.org_id
UNION ALL
SELECT 'inventory.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE i.org_id IS NULL),
  count(*) FILTER (WHERE i.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.inventory i LEFT JOIN public.organizations o ON o.id = i.org_id
UNION ALL
SELECT 'quotes.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE q.org_id IS NULL),
  count(*) FILTER (WHERE q.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.quotes q LEFT JOIN public.organizations o ON o.id = q.org_id
UNION ALL
SELECT 'appointments.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE a.org_id IS NULL),
  count(*) FILTER (WHERE a.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.appointments a LEFT JOIN public.organizations o ON o.id = a.org_id
UNION ALL
SELECT 'communications.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE m.org_id IS NULL),
  count(*) FILTER (WHERE m.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.communications m LEFT JOIN public.organizations o ON o.id = m.org_id
UNION ALL
SELECT 'documents.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE d.org_id IS NULL),
  count(*) FILTER (WHERE d.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.documents d LEFT JOIN public.organizations o ON o.id = d.org_id
UNION ALL
SELECT 'integration_settings.org_id -> organizations(id)', true,
  count(*),
  count(*) FILTER (WHERE s.org_id IS NULL),
  count(*) FILTER (WHERE s.org_id IS NOT NULL AND o.id IS NULL),
  0
FROM public.integration_settings s LEFT JOIN public.organizations o ON o.id = s.org_id;

-- ----------------------------------------------------------------------------
-- AUDIT D: COMPOSITE KEY READINESS (counts only — zero key values returned)
-- ----------------------------------------------------------------------------
SELECT jsonb_build_object(
  'organizations_total', (SELECT count(*) FROM public.organizations),
  'dup_users_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.users GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_clients_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.clients GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_quotes_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.quotes GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_appointments_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.appointments GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_communications_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.communications GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_documents_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.documents GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_inventory_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.inventory GROUP BY 1, 2 HAVING count(*) > 1) s),
  'dup_users_id_pk', (SELECT count(*) FROM (SELECT id FROM public.users GROUP BY 1 HAVING count(*) > 1) s),
  'dup_clients_id_pk', (SELECT count(*) FROM (SELECT id FROM public.clients GROUP BY 1 HAVING count(*) > 1) s),
  'users_null_org_id', (SELECT count(*) FROM public.users WHERE org_id IS NULL),
  'users_null_id', (SELECT count(*) FROM public.users WHERE id IS NULL),
  'clients_null_org_id', (SELECT count(*) FROM public.clients WHERE org_id IS NULL),
  'clients_null_id', (SELECT count(*) FROM public.clients WHERE id IS NULL),
  'quotes_null_org_id', (SELECT count(*) FROM public.quotes WHERE org_id IS NULL),
  'quotes_null_client_id', (SELECT count(*) FROM public.quotes WHERE client_id IS NULL),
  'quotes_null_artist_id', (SELECT count(*) FROM public.quotes WHERE artist_id IS NULL),
  'quotes_orphan_client', (SELECT count(*) FROM public.quotes q LEFT JOIN public.clients c ON c.id = q.client_id WHERE q.client_id IS NOT NULL AND c.id IS NULL),
  'quotes_cross_org_client', (SELECT count(*) FROM public.quotes q JOIN public.clients c ON c.id = q.client_id WHERE c.org_id IS DISTINCT FROM q.org_id),
  'quotes_orphan_artist', (SELECT count(*) FROM public.quotes q LEFT JOIN public.users u ON u.id = q.artist_id WHERE q.artist_id IS NOT NULL AND u.id IS NULL),
  'quotes_cross_org_artist', (SELECT count(*) FROM public.quotes q JOIN public.users u ON u.id = q.artist_id WHERE u.org_id IS DISTINCT FROM q.org_id),
  'appointments_cross_org_client', (SELECT count(*) FROM public.appointments a JOIN public.clients c ON c.id = a.client_id WHERE c.org_id IS DISTINCT FROM a.org_id),
  'communications_cross_org_client', (SELECT count(*) FROM public.communications m JOIN public.clients c ON c.id = m.client_id WHERE c.org_id IS DISTINCT FROM m.org_id),
  'documents_cross_org_client', (SELECT count(*) FROM public.documents d JOIN public.clients c ON c.id = d.client_id WHERE c.org_id IS DISTINCT FROM d.org_id)
) AS audit_d_composite_readiness;

-- ----------------------------------------------------------------------------
-- AUDIT E: public.users.id <-> auth.users.id COMPATIBILITY (counts only!)
-- ----------------------------------------------------------------------------
WITH uuid_re AS (
  SELECT '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' AS pat
)
SELECT jsonb_build_object(
  'public_users_id_type', (
    SELECT data_type FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'users' AND column_name = 'id'
  ),
  'auth_users_id_type', (
    SELECT data_type FROM information_schema.columns
    WHERE table_schema = 'auth' AND table_name = 'users' AND column_name = 'id'
  ),
  'public_users_total', (SELECT count(*) FROM public.users),
  'uuid_valid_ids', (SELECT count(*) FROM public.users WHERE id IS NOT NULL AND id::text ~* (SELECT pat FROM uuid_re)),
  'non_uuid_ids', (SELECT count(*) FROM public.users WHERE id IS NOT NULL AND id::text !~* (SELECT pat FROM uuid_re)),
  'matching_auth_users_ids', (SELECT count(*) FROM public.users u JOIN auth.users a ON a.id::text = u.id::text),
  'unmatched_public_users_ids', (SELECT count(*) FROM public.users u LEFT JOIN auth.users a ON a.id::text = u.id::text WHERE a.id IS NULL),
  'auth_users_total', (SELECT count(*) FROM auth.users),
  'auth_users_without_public_users', (SELECT count(*) FROM auth.users a LEFT JOIN public.users u ON u.id::text = a.id::text WHERE u.id IS NULL),
  'null_org_id', (SELECT count(*) FROM public.users WHERE org_id IS NULL),
  'empty_org_id', (SELECT count(*) FROM public.users WHERE org_id IS NOT NULL AND btrim(org_id) = ''),
  'active_users_total', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false)),
  'active_admin_count', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'admin'),
  'active_artist_count', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'artist'),
  'active_owner_count', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'owner'),
  'active_su_count', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) = 'su'),
  'active_non_uuid_count', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false) AND (id IS NULL OR id::text !~* (SELECT pat FROM uuid_re))),
  'active_unmatched_auth_count', (SELECT count(*) FROM public.users u LEFT JOIN auth.users a ON a.id::text = u.id::text WHERE NOT COALESCE(u.is_deleted, false) AND a.id IS NULL),
  'active_shop_role_null_org_count', (SELECT count(*) FROM public.users WHERE NOT COALESCE(is_deleted, false) AND lower(btrim(role)) IN ('admin','artist','owner') AND (org_id IS NULL OR btrim(org_id) = ''))
) AS audit_e_users_auth_compat;
