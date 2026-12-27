-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-D6-preflight-readonly.sql
-- Purpose: Read-only preflight for Package D6 (public.documents admin-only archive RLS)
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
-- ============================================================================
WITH doc AS (
  SELECT c.oid, pg_get_userbyid(c.relowner) AS owner, c.relrowsecurity, c.relforcerowsecurity, c.relacl::text AS relacl,
         (SELECT count(*) FROM pg_policy p WHERE p.polrelid = c.oid) AS policy_count
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname='public'
  WHERE c.relname='documents' AND c.relkind='r'
),
checks AS (
  SELECT 1 AS ord, 'pg_major_version_17' AS check_name,
    CASE WHEN current_setting('server_version_num')::int / 10000 = 17 THEN 'PASS' ELSE 'BLOCKED' END AS status,
    current_setting('server_version') AS detail
  UNION ALL
  SELECT 2, 'documents_8_cols_owned_by_postgres_rls_off',
    CASE WHEN EXISTS (SELECT 1 FROM doc WHERE owner='postgres' AND NOT relrowsecurity AND NOT relforcerowsecurity AND policy_count=0)
      AND (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='documents') = 8
      THEN 'PASS' ELSE 'BLOCKED' END,
    '8 cols, owner=postgres, RLS=false, FORCE=false, policies=0'
  UNION ALL
  SELECT 3, 'documents_package_a_grants_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM doc WHERE relacl NOT LIKE '{=%' AND relacl NOT LIKE '%,=%'
        AND NOT has_table_privilege('anon', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'SELECT')
        AND has_table_privilege('authenticated', oid, 'INSERT')
        AND has_table_privilege('authenticated', oid, 'UPDATE')
        AND NOT has_table_privilege('authenticated', oid, 'DELETE')
        AND has_table_privilege('service_role', oid, 'MAINTAIN')
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'PUBLIC/anon none, authenticated arw, service_role all 8'
  UNION ALL
  SELECT 4, 'is_shop_admin_helper_intact',
    CASE WHEN EXISTS (
      SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace AND n.nspname='public'
      WHERE p.proname='is_shop_admin' AND md5(p.prosrc)='82ca701cb493da5f8f022dd7005a4872'
        AND p.prosecdef AND p.proconfig=ARRAY['search_path=public, pg_temp']
    ) THEN 'PASS' ELSE 'BLOCKED' END,
    'Package C is_shop_admin(text) intact'
  UNION ALL
  SELECT 5, 'documents_zero_triggers_row_count_only',
    CASE WHEN (SELECT count(*) FROM pg_trigger tg JOIN doc ON tg.tgrelid=doc.oid WHERE NOT tg.tgisinternal) = 0
      THEN 'PASS' ELSE 'BLOCKED' END,
    'rows=' || (SELECT count(*)::text FROM public.documents) || ', triggers=0'
  UNION ALL
  SELECT 6, 'origin_main_retire_document_service_prereq',
    'WARN',
    'promote origin/nightly (>= a1ebf164) FIRST (origin/main DocumentService still writes public.documents & default-admin-uuid)'
  UNION ALL
  SELECT 7, 'storage_bucket_documents_public_warning',
    'WARN',
    'public_bucket=' || COALESCE((SELECT public::text FROM storage.buckets WHERE id='documents'), 'absent')
      || ', object_count=' || (SELECT count(*)::text FROM storage.objects WHERE bucket_id='documents')
      || ' — RLS does NOT protect Storage/R2 objects; flip bucket private separately'
)
SELECT 0 AS ord, 'OVERALL_VERDICT' AS check_name,
  CASE WHEN bool_and(status <> 'BLOCKED') THEN 'PASS' ELSE 'BLOCKED' END AS status,
  'blocked=' || count(*) FILTER (WHERE status='BLOCKED')::text || ', warn=' || count(*) FILTER (WHERE status='WARN')::text || ', pass=' || count(*) FILTER (WHERE status='PASS')::text AS detail
FROM checks
UNION ALL
SELECT ord, check_name, status, detail FROM checks ORDER BY ord;
