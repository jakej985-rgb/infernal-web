-- Multi-domain reconciliation, aggregate-only platform storage accounting
-- (including private documents and ID scans with zero PII/keys exposed to su),
-- tightening su direct metadata SELECT on media_objects / media_upload_sessions
-- (V-06), and safe conditional lockdown of legacy public.documents /
-- storage.buckets 'documents' when present (safe no-op when absent).

-- ---------------------------------------------------------------------------
-- 1. Multi-domain reconcile usage (canonical lock order: usage -> sessions -> objects)
--    Logs ONLY aggregate byte counts to storage_audit_logs (never doc/ID keys).
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_reconcile_usage(p_organization_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  before_row public.organization_storage_usage%ROWTYPE;
  media_used bigint;
  docs_used bigint;
  id_scans_used bigint;
  computed_used bigint;
  media_reserved bigint;
  docs_reserved bigint;
  id_scans_reserved bigint;
  computed_reserved bigint;
BEGIN
  -- Lock usage row first so concurrent reservations cannot race reconciliation.
  SELECT * INTO before_row
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  PERFORM public.media_expire_sessions(p_organization_id);
  PERFORM public.document_expire_sessions(p_organization_id);
  PERFORM public.id_scan_expire_sessions(p_organization_id);

  SELECT COALESCE(sum(total_size_bytes), 0) INTO media_used
  FROM public.media_objects
  WHERE organization_id = p_organization_id;

  SELECT COALESCE(sum(file_size_bytes), 0) INTO docs_used
  FROM public.client_documents
  WHERE organization_id = p_organization_id
    AND storage_deleted_at IS NULL;

  SELECT COALESCE(sum(file_size_bytes), 0) INTO id_scans_used
  FROM public.client_id_scans
  WHERE organization_id = p_organization_id
    AND storage_deleted_at IS NULL;

  computed_used := media_used + docs_used + id_scans_used;

  SELECT COALESCE(sum(expected_size_bytes + expected_thumbnail_size_bytes), 0) INTO media_reserved
  FROM public.media_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'uploaded', 'finalizing')
    AND expires_at > now();

  SELECT COALESCE(sum(expected_size_bytes), 0) INTO docs_reserved
  FROM public.document_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'finalizing')
    AND expires_at > now();

  SELECT COALESCE(sum(expected_size_bytes), 0) INTO id_scans_reserved
  FROM public.id_scan_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'finalizing')
    AND expires_at > now();

  computed_reserved := media_reserved + docs_reserved + id_scans_reserved;

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = computed_used,
      storage_reserved_bytes = computed_reserved,
      last_reconciled_at = now(),
      updated_at = now()
  WHERE organization_id = p_organization_id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, details
  ) VALUES (
    p_organization_id, NULL, 'system', 'usage_reconciled',
    jsonb_build_object(
      'used_before', before_row.storage_used_bytes,
      'used_after', computed_used,
      'media_used_bytes', media_used,
      'document_used_bytes', docs_used,
      'id_scan_used_bytes', id_scans_used,
      'reserved_before', before_row.storage_reserved_bytes,
      'reserved_after', computed_reserved
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'organization_id', p_organization_id,
    'storage_quota_bytes', before_row.storage_quota_bytes,
    'used_before_bytes', before_row.storage_used_bytes,
    'used_after_bytes', computed_used,
    'media_used_bytes', media_used,
    'document_used_bytes', docs_used,
    'id_scan_used_bytes', id_scans_used,
    'reserved_before_bytes', before_row.storage_reserved_bytes,
    'reserved_after_bytes', computed_reserved,
    'reconciled_at', now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.media_reconcile_usage(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.media_reconcile_usage(text) TO service_role;

-- ---------------------------------------------------------------------------
-- 2. Upgrade platform_storage_aggregates to SECURITY DEFINER (aggregate-only
--    counts/bytes across media_objects, client_documents, and client_id_scans
--    with zero SELECT grant/policy for su on sensitive tables).
--    Preserves exact 6-column return signature and omits zero-count rows.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.platform_storage_aggregates(
  p_organization_id text DEFAULT NULL
)
RETURNS TABLE (
  organization_id text,
  media_category text,
  media_item_count bigint,
  original_bytes bigint,
  thumbnail_bytes bigint,
  thumbnail_object_count bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    m.organization_id,
    m.media_category,
    count(*)::bigint AS media_item_count,
    COALESCE(sum(m.file_size_bytes), 0)::bigint AS original_bytes,
    COALESCE(sum(m.thumbnail_size_bytes), 0)::bigint AS thumbnail_bytes,
    count(*) FILTER (
      WHERE m.thumbnail_size_bytes > 0
        OR (m.thumbnail_object_key IS NOT NULL AND m.thumbnail_object_key <> '')
    )::bigint AS thumbnail_object_count
  FROM public.media_objects m
  WHERE p_organization_id IS NULL OR m.organization_id = p_organization_id
  GROUP BY m.organization_id, m.media_category

  UNION ALL

  SELECT
    d.organization_id,
    'private_document'::text AS media_category,
    count(*)::bigint AS media_item_count,
    COALESCE(sum(d.file_size_bytes), 0)::bigint AS original_bytes,
    0::bigint AS thumbnail_bytes,
    0::bigint AS thumbnail_object_count
  FROM public.client_documents d
  WHERE d.storage_deleted_at IS NULL
    AND (p_organization_id IS NULL OR d.organization_id = p_organization_id)
  GROUP BY d.organization_id

  UNION ALL

  SELECT
    s.organization_id,
    'id_scan'::text AS media_category,
    count(*)::bigint AS media_item_count,
    COALESCE(sum(s.file_size_bytes), 0)::bigint AS original_bytes,
    0::bigint AS thumbnail_bytes,
    0::bigint AS thumbnail_object_count
  FROM public.client_id_scans s
  WHERE s.storage_deleted_at IS NULL
    AND (p_organization_id IS NULL OR s.organization_id = p_organization_id)
  GROUP BY s.organization_id

  ORDER BY 1, 2;
END;
$$;

REVOKE ALL ON FUNCTION public.platform_storage_aggregates(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_storage_aggregates(text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. Tighten V-06: platform 'su' gets aggregate totals only — remove direct
--    SELECT policies on client_photo/appointment_image metadata rows.
--    Note: portfolio/artist_portfolio stay excluded too because admin UI reads
--    platform_storage_aggregates() (SECURITY DEFINER), never media_objects rows.
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "platform_admins_select_media_objects" ON public.media_objects;
DROP POLICY IF EXISTS "platform_admins_select_media_upload_sessions" ON public.media_upload_sessions;

-- Also tighten org_members policies from current_org_id() to current_shop_org_id()
-- so a platform 'su' carrying a non-null org_id still gets 0 rows directly (V-06).
DROP POLICY IF EXISTS "org_members_select_media_objects" ON public.media_objects;
CREATE POLICY "org_members_select_media_objects"
  ON public.media_objects FOR SELECT
  TO authenticated
  USING (organization_id = public.current_shop_org_id());

DROP POLICY IF EXISTS "org_members_select_media_upload_sessions" ON public.media_upload_sessions;
CREATE POLICY "org_members_select_media_upload_sessions"
  ON public.media_upload_sessions FOR SELECT
  TO authenticated
  USING (organization_id = public.current_shop_org_id());

-- Aggregate/redacted session summaries for platform admin dashboard so dropping
-- platform_admins_select_media_upload_sessions does not break admin UI while
-- withholding original_filename, object_key, and user_id from platform su.
CREATE OR REPLACE FUNCTION public.platform_storage_session_summary(
  p_organization_id text DEFAULT NULL
)
RETURNS TABLE (
  organization_id text,
  storage_class text,
  status text,
  session_count bigint,
  reserved_bytes bigint,
  oldest_expires_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    s.organization_id,
    s.storage_class,
    s.status,
    count(*)::bigint AS session_count,
    COALESCE(sum(s.expected_size_bytes + s.expected_thumbnail_size_bytes), 0)::bigint AS reserved_bytes,
    min(s.expires_at) AS oldest_expires_at
  FROM public.media_upload_sessions s
  WHERE s.status IN ('pending', 'uploaded', 'finalizing')
    AND (p_organization_id IS NULL OR s.organization_id = p_organization_id)
  GROUP BY s.organization_id, s.storage_class, s.status

  UNION ALL

  SELECT
    d.organization_id,
    d.storage_class,
    d.status,
    count(*)::bigint AS session_count,
    COALESCE(sum(d.expected_size_bytes), 0)::bigint AS reserved_bytes,
    min(d.expires_at) AS oldest_expires_at
  FROM public.document_upload_sessions d
  WHERE d.status IN ('pending', 'finalizing')
    AND (p_organization_id IS NULL OR d.organization_id = p_organization_id)
  GROUP BY d.organization_id, d.storage_class, d.status

  UNION ALL

  SELECT
    i.organization_id,
    i.storage_class,
    i.status,
    count(*)::bigint AS session_count,
    COALESCE(sum(i.expected_size_bytes), 0)::bigint AS reserved_bytes,
    min(i.expires_at) AS oldest_expires_at
  FROM public.id_scan_upload_sessions i
  WHERE i.status IN ('pending', 'finalizing')
    AND (p_organization_id IS NULL OR i.organization_id = p_organization_id)
  GROUP BY i.organization_id, i.storage_class, i.status

  ORDER BY 1, 2, 3;
END;
$$;

CREATE OR REPLACE FUNCTION public.platform_storage_failed_summary(
  p_limit integer DEFAULT 50
)
RETURNS TABLE (
  id uuid,
  organization_id text,
  media_category text,
  status text,
  expected_size_bytes bigint,
  actual_size_bytes bigint,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  safe_limit integer := GREATEST(1, LEAST(COALESCE(p_limit, 50), 100));
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    s.id,
    s.organization_id,
    s.media_category,
    s.status,
    s.expected_size_bytes,
    s.actual_size_bytes,
    s.created_at
  FROM public.media_upload_sessions s
  WHERE s.status IN ('failed', 'expired', 'cancelled')
  ORDER BY s.created_at DESC
  LIMIT safe_limit;
END;
$$;

REVOKE ALL ON FUNCTION public.platform_storage_session_summary(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.platform_storage_failed_summary(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_storage_session_summary(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.platform_storage_failed_summary(integer) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. Safe conditional lockdown of legacy public.documents & Storage 'documents'
--    bucket (no-op when absent, e.g. on local DB and hosted preview staging).
--    Preserves existing data (never drops tables or deletes binaries).
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  IF to_regclass('public.documents') IS NOT NULL THEN
    -- Remove legacy documents table from supabase_realtime if published.
    IF EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'documents'
    ) THEN
      ALTER PUBLICATION supabase_realtime DROP TABLE public.documents;
    END IF;

    ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;
    REVOKE ALL ON TABLE public.documents FROM PUBLIC, anon, authenticated;
    GRANT ALL ON TABLE public.documents TO service_role;

    -- Drop any legacy permissive policies so public/client reads fail closed
    -- while preserving rows for operator-approved inventory/migration.
    DROP POLICY IF EXISTS "Allow public access to documents" ON public.documents;
    DROP POLICY IF EXISTS "block_all_client_access_legacy_documents" ON public.documents;
    CREATE POLICY "block_all_client_access_legacy_documents"
      ON public.documents FOR ALL TO public USING (false) WITH CHECK (false);
  END IF;

  -- Lock down legacy Supabase Storage 'documents' bucket if present (do NOT
  -- delete any objects; only prevent public reads and direct client writes).
  IF to_regclass('storage.buckets') IS NOT NULL THEN
    UPDATE storage.buckets
    SET public = false
    WHERE id = 'documents' AND public = true;
  END IF;
END;
$$;
