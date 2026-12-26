-- Stage 3: Private documents storage schema, fail-closed append-only audit,
-- zero direct client table access (all reads/writes go through the audited
-- private-documents Edge Function), admin-only authorization until
-- artist/client assignment schema exists, and shared organization quota
-- accounting with canonical lock ordering:
--   1. public.organization_storage_usage (FOR UPDATE)
--   2. public.document_upload_sessions (ORDER BY id FOR UPDATE)
--   3. public.client_documents (FOR UPDATE)
--   4. public.document_audit_logs (INSERT)

CREATE TABLE IF NOT EXISTS public.client_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  client_id uuid NOT NULL,
  appointment_id uuid,
  uploaded_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  provider_id uuid NOT NULL REFERENCES public.storage_providers(id) ON DELETE RESTRICT,
  provider_type text NOT NULL
    CHECK (provider_type IN ('cloudflare_r2', 's3_compatible')),
  storage_class text NOT NULL DEFAULT 'private_document'
    CHECK (storage_class = 'private_document'),
  bucket_key text NOT NULL DEFAULT 'private_document'
    CHECK (bucket_key = 'private_document' OR bucket_key ~ '^r2_docs_[a-z0-9_]+$'),
  object_key text NOT NULL UNIQUE,
  original_filename text NOT NULL DEFAULT '',
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 200),
  notes text NOT NULL DEFAULT '' CHECK (length(notes) <= 2000),
  document_type text NOT NULL
    CHECK (document_type IN ('consent_form', 'waiver', 'aftercare_form', 'intake_form', 'custom')),
  access_scope text NOT NULL DEFAULT 'shop_admin_only'
    CHECK (access_scope IN ('shop_admin_only', 'shop_staff')),
  content_type text NOT NULL
    CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  file_size_bytes bigint NOT NULL CHECK (file_size_bytes > 0),
  sha256_hex text CHECK (sha256_hex IS NULL OR sha256_hex ~ '^[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'pending_storage_delete', 'deleted')),
  deleted_at timestamptz,
  deleted_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  delete_reason text,
  storage_deleted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT client_documents_client_fk
    FOREIGN KEY (organization_id, client_id)
    REFERENCES public.clients (org_id, id)
    ON DELETE RESTRICT,
  CONSTRAINT client_documents_key_prefix
    CHECK (
      left(object_key, 6 + length(organization_id)) = 'docs/' || organization_id || '/'
      AND position('..' IN object_key) = 0
    ),
  CONSTRAINT client_documents_type_scope_check
    CHECK (
      (document_type IN ('intake_form', 'custom') AND access_scope = 'shop_admin_only')
      OR (document_type IN ('consent_form', 'waiver', 'aftercare_form') AND access_scope IN ('shop_admin_only', 'shop_staff'))
    ),
  CONSTRAINT client_documents_delete_state_check
    CHECK (
      (status = 'active' AND deleted_at IS NULL AND storage_deleted_at IS NULL)
      OR (status = 'pending_storage_delete' AND deleted_at IS NOT NULL AND storage_deleted_at IS NULL)
      OR (status = 'deleted' AND deleted_at IS NOT NULL AND storage_deleted_at IS NOT NULL)
    )
);

CREATE INDEX IF NOT EXISTS client_documents_org_client_idx
ON public.client_documents (organization_id, client_id, created_at DESC)
WHERE status = 'active';

CREATE INDEX IF NOT EXISTS client_documents_org_type_idx
ON public.client_documents (organization_id, document_type, created_at DESC)
WHERE status = 'active';

CREATE INDEX IF NOT EXISTS client_documents_org_unpurged_idx
ON public.client_documents (organization_id)
WHERE storage_deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS client_documents_provider_idx
ON public.client_documents (provider_id);

CREATE TABLE IF NOT EXISTS public.document_upload_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  client_id uuid NOT NULL,
  appointment_id uuid,
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  provider_id uuid NOT NULL REFERENCES public.storage_providers(id) ON DELETE RESTRICT,
  provider_type text NOT NULL
    CHECK (provider_type IN ('cloudflare_r2', 's3_compatible')),
  storage_class text NOT NULL DEFAULT 'private_document'
    CHECK (storage_class = 'private_document'),
  bucket_key text NOT NULL DEFAULT 'private_document'
    CHECK (bucket_key = 'private_document' OR bucket_key ~ '^r2_docs_[a-z0-9_]+$'),
  document_id uuid NOT NULL UNIQUE,
  object_key text NOT NULL,
  staging_object_key text NOT NULL,
  original_filename text NOT NULL DEFAULT '',
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 1 AND 200),
  notes text NOT NULL DEFAULT '' CHECK (length(notes) <= 2000),
  document_type text NOT NULL
    CHECK (document_type IN ('consent_form', 'waiver', 'aftercare_form', 'intake_form', 'custom')),
  access_scope text NOT NULL DEFAULT 'shop_admin_only'
    CHECK (access_scope IN ('shop_admin_only', 'shop_staff')),
  content_type text NOT NULL
    CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  expected_size_bytes bigint NOT NULL CHECK (expected_size_bytes > 0),
  actual_size_bytes bigint CHECK (actual_size_bytes IS NULL OR actual_size_bytes >= 0),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'finalizing', 'completed', 'failed', 'expired', 'cancelled')),
  finalizing_token uuid,
  finalizing_started_at timestamptz,
  failure_reason text,
  idempotency_key text,
  request_fingerprint text NOT NULL,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  finalized_at timestamptz,
  CONSTRAINT document_upload_sessions_client_fk
    FOREIGN KEY (organization_id, client_id)
    REFERENCES public.clients (org_id, id)
    ON DELETE RESTRICT,
  CONSTRAINT document_upload_sessions_key_prefix
    CHECK (
      left(object_key, 6 + length(organization_id)) = 'docs/' || organization_id || '/'
      AND position('..' IN object_key) = 0
    ),
  CONSTRAINT document_upload_sessions_staging_prefix
    CHECK (
      left(staging_object_key, 9 + length(organization_id)) = 'staging/' || organization_id || '/'
      AND position('..' IN staging_object_key) = 0
    ),
  CONSTRAINT document_upload_sessions_type_scope_check
    CHECK (
      (document_type IN ('intake_form', 'custom') AND access_scope = 'shop_admin_only')
      OR (document_type IN ('consent_form', 'waiver', 'aftercare_form') AND access_scope IN ('shop_admin_only', 'shop_staff'))
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS document_upload_sessions_idempotency_idx
ON public.document_upload_sessions (organization_id, user_id, idempotency_key)
WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS document_upload_sessions_status_expires_idx
ON public.document_upload_sessions (status, expires_at)
WHERE status IN ('pending', 'finalizing');

CREATE INDEX IF NOT EXISTS document_upload_sessions_org_status_idx
ON public.document_upload_sessions (organization_id, status);

CREATE TABLE IF NOT EXISTS public.document_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL,
  actor_id uuid,
  actor_role text NOT NULL,
  action text NOT NULL CHECK (action IN (
    'upload_reserved', 'upload_finalized', 'upload_failed', 'upload_cancelled',
    'upload_expired', 'upload_rejected_quota', 'metadata_listed',
    'metadata_updated', 'download_authorized', 'download_denied',
    'access_denied', 'delete_requested', 'storage_delete_failed', 'deleted'
  )),
  document_id uuid,
  client_id uuid,
  request_id text,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS document_audit_logs_org_created_idx
ON public.document_audit_logs (organization_id, created_at DESC);

CREATE INDEX IF NOT EXISTS document_audit_logs_doc_created_idx
ON public.document_audit_logs (organization_id, document_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- Immutability & append-only triggers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.guard_client_document_immutability()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
    OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
    OR NEW.client_id IS DISTINCT FROM OLD.client_id
    OR NEW.uploaded_by IS DISTINCT FROM OLD.uploaded_by
    OR NEW.provider_id IS DISTINCT FROM OLD.provider_id
    OR NEW.provider_type IS DISTINCT FROM OLD.provider_type
    OR NEW.storage_class IS DISTINCT FROM OLD.storage_class
    OR NEW.bucket_key IS DISTINCT FROM OLD.bucket_key
    OR NEW.object_key IS DISTINCT FROM OLD.object_key
    OR NEW.content_type IS DISTINCT FROM OLD.content_type
    OR NEW.file_size_bytes IS DISTINCT FROM OLD.file_size_bytes
    OR NEW.sha256_hex IS DISTINCT FROM OLD.sha256_hex
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Private document immutable fields cannot be modified.' USING ERRCODE = '42501';
  END IF;
  IF (OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NULL)
    OR (OLD.storage_deleted_at IS NOT NULL AND NEW.storage_deleted_at IS NULL)
  THEN
    RAISE EXCEPTION 'Deleted private document cannot be restored.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS client_documents_guard_immutability ON public.client_documents;
CREATE TRIGGER client_documents_guard_immutability
BEFORE UPDATE ON public.client_documents
FOR EACH ROW
EXECUTE FUNCTION public.guard_client_document_immutability();

CREATE OR REPLACE FUNCTION public.guard_document_session_immutability()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF OLD.status IN ('pending', 'finalizing', 'completed') THEN
    IF NEW.id IS DISTINCT FROM OLD.id
      OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
      OR NEW.client_id IS DISTINCT FROM OLD.client_id
      OR NEW.user_id IS DISTINCT FROM OLD.user_id
      OR NEW.document_id IS DISTINCT FROM OLD.document_id
      OR NEW.provider_id IS DISTINCT FROM OLD.provider_id
      OR NEW.provider_type IS DISTINCT FROM OLD.provider_type
      OR NEW.storage_class IS DISTINCT FROM OLD.storage_class
      OR NEW.bucket_key IS DISTINCT FROM OLD.bucket_key
      OR NEW.object_key IS DISTINCT FROM OLD.object_key
      OR NEW.staging_object_key IS DISTINCT FROM OLD.staging_object_key
    THEN
      RAISE EXCEPTION 'Active or completed document upload session is immutable.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS document_upload_sessions_guard_immutability ON public.document_upload_sessions;
CREATE TRIGGER document_upload_sessions_guard_immutability
BEFORE UPDATE ON public.document_upload_sessions
FOR EACH ROW
EXECUTE FUNCTION public.guard_document_session_immutability();

CREATE OR REPLACE FUNCTION public.guard_document_audit_append_only()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  RAISE EXCEPTION 'Document audit logs are append-only.' USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS document_audit_logs_append_only ON public.document_audit_logs;
CREATE TRIGGER document_audit_logs_append_only
BEFORE UPDATE OR DELETE ON public.document_audit_logs
FOR EACH ROW
EXECUTE FUNCTION public.guard_document_audit_append_only();

DROP TRIGGER IF EXISTS document_audit_logs_no_truncate ON public.document_audit_logs;
CREATE TRIGGER document_audit_logs_no_truncate
BEFORE TRUNCATE ON public.document_audit_logs
EXECUTE FUNCTION public.guard_document_audit_append_only();

-- ---------------------------------------------------------------------------
-- Zero direct client access (all reads/writes via audited Edge Function)
-- ---------------------------------------------------------------------------

ALTER TABLE public.client_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_upload_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_audit_logs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.client_documents FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.document_upload_sessions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.document_audit_logs FROM PUBLIC, anon, authenticated;

GRANT ALL ON TABLE public.client_documents TO service_role;
GRANT ALL ON TABLE public.document_upload_sessions TO service_role;
GRANT ALL ON TABLE public.document_audit_logs TO service_role;

DROP POLICY IF EXISTS "block_all_client_access_client_documents" ON public.client_documents;
CREATE POLICY "block_all_client_access_client_documents"
ON public.client_documents FOR ALL TO public USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "block_all_client_access_document_upload_sessions" ON public.document_upload_sessions;
CREATE POLICY "block_all_client_access_document_upload_sessions"
ON public.document_upload_sessions FOR ALL TO public USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "block_all_client_access_document_audit_logs" ON public.document_audit_logs;
CREATE POLICY "block_all_client_access_document_audit_logs"
ON public.document_audit_logs FOR ALL TO public USING (false) WITH CHECK (false);

-- ---------------------------------------------------------------------------
-- Service-role RPCs (admin-only per Stage 3 instruction; canonical lock order)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.document_expire_sessions(p_organization_id text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  org record;
  sess record;
  release_total bigint;
  expired_count integer := 0;
BEGIN
  FOR org IN
    SELECT DISTINCT organization_id
    FROM public.document_upload_sessions
    WHERE (
        (status = 'pending' AND expires_at <= now())
        OR (
          status = 'finalizing'
          AND expires_at <= now()
          AND COALESCE(finalizing_started_at, expires_at) <= now() - interval '2 minutes'
        )
      )
      AND (p_organization_id IS NULL OR organization_id = p_organization_id)
    ORDER BY organization_id
  LOOP
    PERFORM 1 FROM public.organization_storage_usage
    WHERE organization_id = org.organization_id
    FOR UPDATE;

    release_total := 0;

    FOR sess IN
      SELECT id, organization_id, user_id, document_id, client_id, expected_size_bytes
      FROM public.document_upload_sessions
      WHERE organization_id = org.organization_id
        AND (
          (status = 'pending' AND expires_at <= now())
          OR (
            status = 'finalizing'
            AND expires_at <= now()
            AND COALESCE(finalizing_started_at, expires_at) <= now() - interval '2 minutes'
          )
        )
      ORDER BY id
      FOR UPDATE
    LOOP
      UPDATE public.document_upload_sessions
      SET status = 'expired',
          finalizing_token = NULL,
          finalizing_started_at = NULL,
          failure_reason = 'Document upload session expired before it was finalized.',
          updated_at = now()
      WHERE id = sess.id;

      release_total := release_total + sess.expected_size_bytes;

      INSERT INTO public.document_audit_logs (
        organization_id, actor_id, actor_role, action, document_id, client_id, details
      ) VALUES (
        sess.organization_id, sess.user_id, 'system', 'upload_expired', sess.document_id, sess.client_id,
        jsonb_build_object('session_id', sess.id, 'released_bytes', sess.expected_size_bytes)
      );

      expired_count := expired_count + 1;
    END LOOP;

    IF release_total > 0 THEN
      UPDATE public.organization_storage_usage
      SET storage_reserved_bytes = GREATEST(0, storage_reserved_bytes - release_total),
          updated_at = now()
      WHERE organization_id = org.organization_id;
    END IF;
  END LOOP;

  RETURN expired_count;
END;
$$;

CREATE OR REPLACE FUNCTION public.document_reserve_upload(
  p_organization_id text,
  p_actor_id uuid,
  p_client_id uuid,
  p_appointment_id uuid,
  p_document_id uuid,
  p_object_key text,
  p_staging_object_key text,
  p_original_filename text,
  p_title text,
  p_notes text,
  p_document_type text,
  p_content_type text,
  p_expected_size_bytes bigint,
  p_idempotency_key text,
  p_request_fingerprint text,
  p_expires_at timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  prov public.storage_providers%ROWTYPE;
  existing public.document_upload_sessions%ROWTYPE;
  client_deleted boolean;
  session_id uuid;
  active_count integer;
  clean_idem text;
  clean_title text;
  clean_notes text;
  access_scope_val text := 'shop_admin_only';
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  IF p_document_type NOT IN ('consent_form', 'waiver', 'aftercare_form', 'intake_form', 'custom') THEN
    RAISE EXCEPTION 'Invalid document type.' USING ERRCODE = '22023';
  END IF;
  IF p_content_type NOT IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf') THEN
    RAISE EXCEPTION 'Unsupported document content type.' USING ERRCODE = '22023';
  END IF;
  IF p_expected_size_bytes IS NULL OR p_expected_size_bytes <= 0 THEN
    RAISE EXCEPTION 'Invalid expected document size.' USING ERRCODE = '22023';
  END IF;
  IF p_expires_at IS NULL OR p_expires_at <= now() THEN
    RAISE EXCEPTION 'Upload expiry must be in the future.' USING ERRCODE = '22023';
  END IF;
  IF p_object_key IS NULL
    OR left(p_object_key, 6 + length(p_organization_id)) <> 'docs/' || p_organization_id || '/'
    OR position('..' IN p_object_key) > 0
  THEN
    RAISE EXCEPTION 'Invalid document object key.' USING ERRCODE = '22023';
  END IF;
  IF p_staging_object_key IS NULL
    OR left(p_staging_object_key, 9 + length(p_organization_id)) <> 'staging/' || p_organization_id || '/'
    OR position('..' IN p_staging_object_key) > 0
  THEN
    RAISE EXCEPTION 'Invalid staging object key.' USING ERRCODE = '22023';
  END IF;

  clean_title := btrim(COALESCE(p_title, ''));
  IF length(clean_title) < 1 OR length(clean_title) > 200 THEN
    RAISE EXCEPTION 'Document title must be 1 to 200 characters.' USING ERRCODE = '22023';
  END IF;
  clean_notes := left(COALESCE(p_notes, ''), 2000);

  PERFORM public.document_expire_sessions(p_organization_id);

  -- Lock order step 1: organization_storage_usage.
  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  IF u.uploads_disabled THEN
    RETURN jsonb_build_object('status', 'uploads_disabled');
  END IF;

  -- Verify client belongs to org and is not deleted.
  SELECT COALESCE(c.is_deleted, false) INTO client_deleted
  FROM public.clients c
  WHERE c.id = p_client_id AND c.org_id = p_organization_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'client_not_found');
  END IF;
  IF client_deleted THEN
    RETURN jsonb_build_object('status', 'client_deleted');
  END IF;

  -- Server-side active route resolution for private_document.
  SELECT * INTO prov
  FROM public.storage_providers
  WHERE organization_id = p_organization_id
    AND storage_class = 'private_document'
    AND is_active = true
    AND allow_new_uploads = true
    AND decommissioned_at IS NULL
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'provider_not_configured');
  END IF;

  clean_idem := NULLIF(btrim(COALESCE(p_idempotency_key, '')), '');

  -- Lock order step 2: upload session.
  IF clean_idem IS NOT NULL THEN
    SELECT * INTO existing
    FROM public.document_upload_sessions s
    WHERE s.organization_id = p_organization_id
      AND s.user_id = p_actor_id
      AND s.idempotency_key = clean_idem
    FOR UPDATE;

    IF FOUND THEN
      IF existing.request_fingerprint IS DISTINCT FROM p_request_fingerprint THEN
        RETURN jsonb_build_object('status', 'idempotency_conflict');
      END IF;
      IF existing.status = 'completed' THEN
        RETURN jsonb_build_object('status', 'completed', 'session_id', existing.id, 'document_id', existing.document_id);
      END IF;
      IF existing.status = 'finalizing' THEN
        RETURN jsonb_build_object('status', 'finalizing', 'session_id', existing.id, 'document_id', existing.document_id);
      END IF;
      IF existing.status = 'pending' AND existing.expires_at > now() THEN
        RETURN jsonb_build_object(
          'status', 'idempotent',
          'session_id', existing.id,
          'document_id', existing.document_id,
          'provider_id', existing.provider_id,
          'provider_type', existing.provider_type,
          'bucket_key', existing.bucket_key,
          'object_key', existing.object_key,
          'staging_object_key', existing.staging_object_key,
          'document_type', existing.document_type,
          'content_type', existing.content_type,
          'expected_size_bytes', existing.expected_size_bytes,
          'expires_at', existing.expires_at
        );
      END IF;
      session_id := existing.id;
    END IF;
  END IF;

  SELECT count(*) INTO active_count
  FROM public.document_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'finalizing')
    AND expires_at > now();

  IF active_count >= 50 THEN
    RETURN jsonb_build_object('status', 'too_many_pending_uploads');
  END IF;

  IF u.storage_used_bytes + u.storage_reserved_bytes + p_expected_size_bytes > u.storage_quota_bytes THEN
    RETURN jsonb_build_object(
      'status', 'quota_exceeded',
      'quota_bytes', u.storage_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', u.storage_reserved_bytes,
      'requested_bytes', p_expected_size_bytes
    );
  END IF;

  IF session_id IS NULL THEN
    INSERT INTO public.document_upload_sessions (
      organization_id, client_id, appointment_id, user_id,
      provider_id, provider_type, storage_class, bucket_key,
      document_id, object_key, staging_object_key,
      original_filename, title, notes, document_type, access_scope,
      content_type, expected_size_bytes, idempotency_key, request_fingerprint, expires_at
    ) VALUES (
      p_organization_id, p_client_id, p_appointment_id, p_actor_id,
      prov.id, prov.provider_type, 'private_document', prov.bucket_key,
      p_document_id, p_object_key, p_staging_object_key,
      left(COALESCE(p_original_filename, ''), 200), clean_title, clean_notes, p_document_type, access_scope_val,
      p_content_type, p_expected_size_bytes, clean_idem, p_request_fingerprint, p_expires_at
    )
    RETURNING id INTO session_id;
  ELSE
    UPDATE public.document_upload_sessions
    SET client_id = p_client_id,
        appointment_id = p_appointment_id,
        provider_id = prov.id,
        provider_type = prov.provider_type,
        bucket_key = prov.bucket_key,
        document_id = p_document_id,
        object_key = p_object_key,
        staging_object_key = p_staging_object_key,
        original_filename = left(COALESCE(p_original_filename, ''), 200),
        title = clean_title,
        notes = clean_notes,
        document_type = p_document_type,
        access_scope = access_scope_val,
        content_type = p_content_type,
        expected_size_bytes = p_expected_size_bytes,
        actual_size_bytes = NULL,
        status = 'pending',
        finalizing_token = NULL,
        finalizing_started_at = NULL,
        failure_reason = NULL,
        request_fingerprint = p_request_fingerprint,
        expires_at = p_expires_at,
        updated_at = now(),
        finalized_at = NULL
    WHERE id = session_id;
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_reserved_bytes = storage_reserved_bytes + p_expected_size_bytes,
      updated_at = now()
  WHERE organization_id = p_organization_id;

  -- Lock order step 4: audit insert (zero keys/filenames/URLs).
  INSERT INTO public.document_audit_logs (
    organization_id, actor_id, actor_role, action, document_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin', 'upload_reserved', p_document_id, p_client_id,
    jsonb_build_object(
      'session_id', session_id,
      'document_type', p_document_type,
      'content_type', p_content_type,
      'expected_size_bytes', p_expected_size_bytes
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'session_id', session_id,
    'document_id', p_document_id,
    'provider_id', prov.id,
    'provider_type', prov.provider_type,
    'bucket_key', prov.bucket_key,
    'object_key', p_object_key,
    'staging_object_key', p_staging_object_key,
    'document_type', p_document_type,
    'content_type', p_content_type,
    'expected_size_bytes', p_expected_size_bytes,
    'expires_at', p_expires_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.document_begin_finalize(
  p_session_id uuid,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.document_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  claim_token uuid;
BEGIN
  SELECT * INTO s FROM public.document_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, s.organization_id);

  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  SELECT * INTO s
  FROM public.document_upload_sessions
  WHERE id = p_session_id
  FOR UPDATE;

  IF s.status = 'completed' THEN
    RETURN jsonb_build_object(
      'status', 'completed',
      'document_id', s.document_id,
      'actual_size_bytes', COALESCE(s.actual_size_bytes, s.expected_size_bytes)
    );
  END IF;

  IF s.expires_at <= now() AND s.status IN ('pending', 'finalizing') THEN
    PERFORM public.document_expire_sessions(s.organization_id);
    RETURN jsonb_build_object('status', 'expired');
  END IF;

  IF u.uploads_disabled THEN
    RETURN jsonb_build_object('status', 'uploads_disabled');
  END IF;

  IF s.status = 'finalizing' THEN
    RETURN jsonb_build_object('status', 'finalizing');
  END IF;

  IF s.status <> 'pending' THEN
    RETURN jsonb_build_object('status', 'invalid_state', 'session_status', s.status);
  END IF;

  claim_token := gen_random_uuid();
  UPDATE public.document_upload_sessions
  SET status = 'finalizing',
      finalizing_token = claim_token,
      finalizing_started_at = now(),
      updated_at = now()
  WHERE id = s.id;

  RETURN jsonb_build_object('status', 'claimed', 'finalizing_token', claim_token);
END;
$$;

CREATE OR REPLACE FUNCTION public.document_release_finalize_lock(
  p_session_id uuid,
  p_finalizing_token uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.document_upload_sessions%ROWTYPE;
BEGIN
  SELECT * INTO s FROM public.document_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  SELECT * INTO s FROM public.document_upload_sessions WHERE id = p_session_id FOR UPDATE;
  IF s.status = 'finalizing' AND s.finalizing_token = p_finalizing_token THEN
    UPDATE public.document_upload_sessions
    SET status = 'pending',
        finalizing_token = NULL,
        finalizing_started_at = NULL,
        updated_at = now()
    WHERE id = s.id;
    RETURN jsonb_build_object('status', 'released');
  END IF;
  RETURN jsonb_build_object('status', 'noop', 'session_status', s.status);
END;
$$;

CREATE OR REPLACE FUNCTION public.document_finalize_upload(
  p_session_id uuid,
  p_actor_id uuid,
  p_actual_size_bytes bigint,
  p_finalizing_token uuid,
  p_sha256_hex text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.document_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  new_reserved bigint;
  new_used bigint;
BEGIN
  IF p_actual_size_bytes IS NULL OR p_actual_size_bytes <= 0 THEN
    RAISE EXCEPTION 'Invalid actual document size.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO s FROM public.document_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, s.organization_id);

  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  SELECT * INTO s
  FROM public.document_upload_sessions
  WHERE id = p_session_id
  FOR UPDATE;

  IF s.status = 'completed' THEN
    RETURN jsonb_build_object('status', 'completed', 'document_id', s.document_id, 'already_finalized', true);
  END IF;

  IF s.status <> 'finalizing' OR s.finalizing_token IS DISTINCT FROM p_finalizing_token THEN
    RETURN jsonb_build_object('status', 'invalid_state', 'session_status', s.status);
  END IF;

  IF u.uploads_disabled THEN
    RETURN jsonb_build_object('status', 'uploads_disabled');
  END IF;

  new_reserved := GREATEST(0, u.storage_reserved_bytes - s.expected_size_bytes);
  new_used := u.storage_used_bytes + p_actual_size_bytes;

  IF new_used + new_reserved > u.storage_quota_bytes THEN
    UPDATE public.organization_storage_usage
    SET storage_reserved_bytes = new_reserved, updated_at = now()
    WHERE organization_id = s.organization_id;

    UPDATE public.document_upload_sessions
    SET status = 'failed',
        finalizing_token = NULL,
        finalizing_started_at = NULL,
        failure_reason = 'Verified document size exceeds the remaining storage quota.',
        actual_size_bytes = p_actual_size_bytes,
        updated_at = now()
    WHERE id = s.id;

    INSERT INTO public.document_audit_logs (
      organization_id, actor_id, actor_role, action, document_id, client_id, details
    ) VALUES (
      s.organization_id, p_actor_id, 'admin', 'upload_rejected_quota', s.document_id, s.client_id,
      jsonb_build_object('session_id', s.id, 'actual_size_bytes', p_actual_size_bytes)
    );

    RETURN jsonb_build_object(
      'status', 'quota_exceeded',
      'quota_bytes', u.storage_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', new_reserved,
      'actual_bytes', p_actual_size_bytes
    );
  END IF;

  INSERT INTO public.client_documents (
    id, organization_id, client_id, appointment_id, uploaded_by,
    provider_id, provider_type, storage_class, bucket_key,
    object_key, original_filename, title, notes, document_type, access_scope,
    content_type, file_size_bytes, sha256_hex, status, created_at, updated_at
  ) VALUES (
    s.document_id, s.organization_id, s.client_id, s.appointment_id, s.user_id,
    s.provider_id, s.provider_type, s.storage_class, s.bucket_key,
    s.object_key, s.original_filename, s.title, s.notes, s.document_type, s.access_scope,
    s.content_type, p_actual_size_bytes, p_sha256_hex, 'active', now(), now()
  );

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = new_used,
      storage_reserved_bytes = new_reserved,
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.document_upload_sessions
  SET status = 'completed',
      finalizing_token = NULL,
      finalizing_started_at = NULL,
      actual_size_bytes = p_actual_size_bytes,
      failure_reason = NULL,
      finalized_at = now(),
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.document_audit_logs (
    organization_id, actor_id, actor_role, action, document_id, client_id, details
  ) VALUES (
    s.organization_id, p_actor_id, 'admin', 'upload_finalized', s.document_id, s.client_id,
    jsonb_build_object(
      'session_id', s.id,
      'document_type', s.document_type,
      'content_type', s.content_type,
      'file_size_bytes', p_actual_size_bytes
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'document_id', s.document_id,
    'file_size_bytes', p_actual_size_bytes,
    'content_type', s.content_type,
    'document_type', s.document_type
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.document_fail_upload(
  p_session_id uuid,
  p_actor_id uuid DEFAULT NULL,
  p_reason text DEFAULT 'Upload failed.',
  p_status text DEFAULT 'failed',
  p_finalizing_token uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.document_upload_sessions%ROWTYPE;
  clean_reason text;
BEGIN
  IF p_status NOT IN ('failed', 'cancelled') THEN
    RAISE EXCEPTION 'Invalid failure status.' USING ERRCODE = '22023';
  END IF;

  clean_reason := left(COALESCE(NULLIF(btrim(p_reason), ''), 'Upload failed.'), 500);

  SELECT * INTO s FROM public.document_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  IF p_actor_id IS NOT NULL THEN
    PERFORM public.assert_actor_is_shop_privileged(p_actor_id, s.organization_id);
  END IF;

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  SELECT * INTO s FROM public.document_upload_sessions WHERE id = p_session_id FOR UPDATE;
  IF s.status = 'completed' THEN
    RETURN jsonb_build_object('status', 'completed', 'session_status', s.status);
  END IF;
  IF s.status = 'finalizing' THEN
    IF p_finalizing_token IS NULL OR s.finalizing_token IS DISTINCT FROM p_finalizing_token THEN
      RETURN jsonb_build_object('status', 'finalizing', 'session_status', s.status);
    END IF;
  ELSIF s.status <> 'pending' THEN
    RETURN jsonb_build_object('status', 'noop', 'session_status', s.status);
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_reserved_bytes = GREATEST(0, storage_reserved_bytes - s.expected_size_bytes),
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.document_upload_sessions
  SET status = p_status,
      finalizing_token = NULL,
      finalizing_started_at = NULL,
      failure_reason = clean_reason,
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.document_audit_logs (
    organization_id, actor_id, actor_role, action, document_id, client_id, details
  ) VALUES (
    s.organization_id, COALESCE(p_actor_id, s.user_id),
    CASE WHEN p_actor_id IS NULL THEN 'system' ELSE 'admin' END,
    CASE WHEN p_status = 'cancelled' THEN 'upload_cancelled' ELSE 'upload_failed' END,
    s.document_id, s.client_id,
    jsonb_build_object('session_id', s.id, 'reason', clean_reason, 'released_bytes', s.expected_size_bytes)
  );

  RETURN jsonb_build_object('status', 'ok', 'session_status', p_status, 'released_bytes', s.expected_size_bytes);
END;
$$;

CREATE OR REPLACE FUNCTION public.document_begin_delete(
  p_document_id uuid,
  p_organization_id text,
  p_actor_id uuid,
  p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  d public.client_documents%ROWTYPE;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO d
  FROM public.client_documents
  WHERE id = p_document_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  IF d.status = 'deleted' THEN
    RETURN jsonb_build_object('status', 'already_deleted', 'released_bytes', 0);
  END IF;

  IF d.status = 'active' THEN
    UPDATE public.client_documents
    SET status = 'pending_storage_delete',
        deleted_at = now(),
        deleted_by = p_actor_id,
        delete_reason = left(COALESCE(NULLIF(btrim(COALESCE(p_reason, '')), ''), 'Manual deletion'), 500),
        updated_at = now()
    WHERE id = d.id;

    INSERT INTO public.document_audit_logs (
      organization_id, actor_id, actor_role, action, document_id, client_id, details
    ) VALUES (
      p_organization_id, p_actor_id, 'admin', 'delete_requested', d.id, d.client_id,
      jsonb_build_object('document_type', d.document_type, 'file_size_bytes', d.file_size_bytes)
    );
  END IF;

  RETURN jsonb_build_object(
    'status', 'ready_to_delete',
    'document_id', d.id,
    'provider_id', d.provider_id,
    'provider_type', d.provider_type,
    'bucket_key', d.bucket_key,
    'object_key', d.object_key,
    'file_size_bytes', d.file_size_bytes
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.document_confirm_storage_deleted(
  p_document_id uuid,
  p_organization_id text,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  d public.client_documents%ROWTYPE;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO d
  FROM public.client_documents
  WHERE id = p_document_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  IF d.status = 'deleted' THEN
    RETURN jsonb_build_object('status', 'already_deleted', 'released_bytes', 0);
  END IF;

  IF d.status <> 'pending_storage_delete' THEN
    RETURN jsonb_build_object('status', 'invalid_state');
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = GREATEST(0, storage_used_bytes - d.file_size_bytes),
      updated_at = now()
  WHERE organization_id = p_organization_id;

  UPDATE public.client_documents
  SET status = 'deleted',
      storage_deleted_at = now(),
      updated_at = now()
  WHERE id = d.id;

  INSERT INTO public.document_audit_logs (
    organization_id, actor_id, actor_role, action, document_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin', 'deleted', d.id, d.client_id,
    jsonb_build_object('released_bytes', d.file_size_bytes)
  );

  RETURN jsonb_build_object('status', 'ok', 'released_bytes', d.file_size_bytes);
END;
$$;

CREATE OR REPLACE FUNCTION public.document_update_metadata(
  p_document_id uuid,
  p_organization_id text,
  p_actor_id uuid,
  p_title text DEFAULT NULL,
  p_notes text DEFAULT NULL,
  p_document_type text DEFAULT NULL,
  p_update_appointment boolean DEFAULT false,
  p_appointment_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  d public.client_documents%ROWTYPE;
  new_title text;
  new_notes text;
  new_type text;
  new_appt uuid;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO d
  FROM public.client_documents
  WHERE id = p_document_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND OR d.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  new_title := CASE WHEN p_title IS NULL THEN d.title ELSE btrim(p_title) END;
  IF length(new_title) < 1 OR length(new_title) > 200 THEN
    RAISE EXCEPTION 'Document title must be 1 to 200 characters.' USING ERRCODE = '22023';
  END IF;
  new_notes := CASE WHEN p_notes IS NULL THEN d.notes ELSE left(p_notes, 2000) END;
  new_type := COALESCE(p_document_type, d.document_type);
  IF new_type NOT IN ('consent_form', 'waiver', 'aftercare_form', 'intake_form', 'custom') THEN
    RAISE EXCEPTION 'Invalid document type.' USING ERRCODE = '22023';
  END IF;
  new_appt := CASE WHEN p_update_appointment THEN p_appointment_id ELSE d.appointment_id END;

  UPDATE public.client_documents
  SET title = new_title,
      notes = new_notes,
      document_type = new_type,
      appointment_id = new_appt,
      updated_at = now()
  WHERE id = d.id;

  INSERT INTO public.document_audit_logs (
    organization_id, actor_id, actor_role, action, document_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin', 'metadata_updated', d.id, d.client_id,
    jsonb_build_object(
      'document_type_before', d.document_type,
      'document_type_after', new_type,
      'title_changed', (d.title IS DISTINCT FROM new_title),
      'notes_changed', (d.notes IS DISTINCT FROM new_notes),
      'appointment_changed', (d.appointment_id IS DISTINCT FROM new_appt)
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'document_id', d.id,
    'title', new_title,
    'notes', new_notes,
    'document_type', new_type,
    'appointment_id', new_appt,
    'updated_at', now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.document_expire_sessions(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_reserve_upload(
  text, uuid, uuid, uuid, uuid, text, text, text, text, text, text, text, bigint, text, text, timestamptz
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_begin_finalize(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_release_finalize_lock(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_finalize_upload(uuid, uuid, bigint, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_fail_upload(uuid, uuid, text, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_begin_delete(uuid, text, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_confirm_storage_deleted(uuid, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.document_update_metadata(uuid, text, uuid, text, text, text, boolean, uuid) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.document_expire_sessions(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_reserve_upload(
  text, uuid, uuid, uuid, uuid, text, text, text, text, text, text, text, bigint, text, text, timestamptz
) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_begin_finalize(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_release_finalize_lock(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_finalize_upload(uuid, uuid, bigint, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_fail_upload(uuid, uuid, text, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_begin_delete(uuid, text, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_confirm_storage_deleted(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.document_update_metadata(uuid, text, uuid, text, text, text, boolean, uuid) TO service_role;
