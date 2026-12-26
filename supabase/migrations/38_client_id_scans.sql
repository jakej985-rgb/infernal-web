-- Stage 4: Client ID-scan storage schema.
--
-- Security invariants:
--   * D2: Dedicated storage_class = 'id_scan' and isolated bucket_key 'id_scan'.
--   * D3/D4/D7: Shop 'admin' ONLY (no artist, no platform 'su', no break-glass).
--   * D5: Manual deletion only, no automatic purge, legal hold + retention metadata.
--   * D6: Client hard-delete blocked via ON DELETE RESTRICT; client soft-delete
--     preserves existing ID scans while blocking new uploads.
--   * D8: JPEG, PNG, WebP only; max 10 MiB; no PDF, HEIC, or thumbnails.
--   * D11: ZERO direct client SELECT/INSERT/UPDATE/DELETE on client_id_scans,
--     id_scan_upload_sessions, or id_scan_audit_logs (all access via audited
--     id-scans Edge Function).
--   * Canonical lock order:
--     1. public.organization_storage_usage (FOR UPDATE)
--     2. public.id_scan_upload_sessions (ORDER BY id FOR UPDATE)
--     3. public.client_id_scans (FOR UPDATE)
--     4. public.id_scan_audit_logs (INSERT)

CREATE TABLE IF NOT EXISTS public.client_id_scans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  client_id uuid NOT NULL,
  uploaded_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  provider_id uuid NOT NULL REFERENCES public.storage_providers(id) ON DELETE RESTRICT,
  provider_type text NOT NULL
    CHECK (provider_type IN ('cloudflare_r2', 's3_compatible')),
  storage_class text NOT NULL DEFAULT 'id_scan'
    CHECK (storage_class = 'id_scan'),
  bucket_key text NOT NULL DEFAULT 'id_scan'
    CHECK (bucket_key = 'id_scan' OR bucket_key ~ '^r2_id_scans_[a-z0-9_]+$'),
  object_key text NOT NULL UNIQUE,
  id_document_type text NOT NULL DEFAULT 'government_id'
    CHECK (id_document_type IN ('government_id', 'drivers_license', 'passport', 'state_id', 'military_id', 'other_official_id')),
  scan_side text NOT NULL DEFAULT 'single'
    CHECK (scan_side IN ('front', 'back', 'single')),
  content_type text NOT NULL
    CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp')),
  file_size_bytes bigint NOT NULL
    CHECK (file_size_bytes > 0 AND file_size_bytes <= 10485760),
  sha256_hex text CHECK (sha256_hex IS NULL OR sha256_hex ~ '^[0-9a-f]{64}$'),
  status text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'pending_storage_delete', 'deleted')),
  retention_expires_at timestamptz,
  legal_hold boolean NOT NULL DEFAULT false,
  legal_hold_reason text,
  legal_hold_set_at timestamptz,
  legal_hold_set_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  deleted_at timestamptz,
  deleted_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  delete_reason text,
  storage_deleted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT client_id_scans_client_fk
    FOREIGN KEY (organization_id, client_id)
    REFERENCES public.clients (org_id, id)
    ON DELETE RESTRICT,
  CONSTRAINT client_id_scans_key_prefix
    CHECK (
      left(object_key, 3 + length(organization_id)) = 'o/' || organization_id || '/'
      AND position('..' IN object_key) = 0
    ),
  CONSTRAINT client_id_scans_delete_state_check
    CHECK (
      (status = 'active' AND deleted_at IS NULL AND storage_deleted_at IS NULL)
      OR (status = 'pending_storage_delete' AND deleted_at IS NOT NULL AND storage_deleted_at IS NULL AND legal_hold = false)
      OR (status = 'deleted' AND deleted_at IS NOT NULL AND storage_deleted_at IS NOT NULL AND legal_hold = false)
    ),
  CONSTRAINT client_id_scans_legal_hold_consistency
    CHECK (legal_hold = false OR (deleted_at IS NULL AND storage_deleted_at IS NULL))
);

CREATE INDEX IF NOT EXISTS client_id_scans_org_client_idx
ON public.client_id_scans (organization_id, client_id, created_at DESC)
WHERE status = 'active';

CREATE INDEX IF NOT EXISTS client_id_scans_org_unpurged_idx
ON public.client_id_scans (organization_id)
WHERE storage_deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS client_id_scans_org_retention_idx
ON public.client_id_scans (organization_id, retention_expires_at)
WHERE status = 'active' AND retention_expires_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS client_id_scans_provider_idx
ON public.client_id_scans (provider_id);

CREATE TABLE IF NOT EXISTS public.id_scan_upload_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE RESTRICT,
  client_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  provider_id uuid NOT NULL REFERENCES public.storage_providers(id) ON DELETE RESTRICT,
  provider_type text NOT NULL
    CHECK (provider_type IN ('cloudflare_r2', 's3_compatible')),
  storage_class text NOT NULL DEFAULT 'id_scan'
    CHECK (storage_class = 'id_scan'),
  bucket_key text NOT NULL DEFAULT 'id_scan'
    CHECK (bucket_key = 'id_scan' OR bucket_key ~ '^r2_id_scans_[a-z0-9_]+$'),
  id_scan_id uuid NOT NULL UNIQUE,
  object_key text NOT NULL,
  staging_object_key text NOT NULL,
  id_document_type text NOT NULL DEFAULT 'government_id'
    CHECK (id_document_type IN ('government_id', 'drivers_license', 'passport', 'state_id', 'military_id', 'other_official_id')),
  scan_side text NOT NULL DEFAULT 'single'
    CHECK (scan_side IN ('front', 'back', 'single')),
  content_type text NOT NULL
    CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp')),
  expected_size_bytes bigint NOT NULL
    CHECK (expected_size_bytes > 0 AND expected_size_bytes <= 10485760),
  actual_size_bytes bigint CHECK (actual_size_bytes IS NULL OR actual_size_bytes >= 0),
  retention_expires_at timestamptz,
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
  CONSTRAINT id_scan_upload_sessions_client_fk
    FOREIGN KEY (organization_id, client_id)
    REFERENCES public.clients (org_id, id)
    ON DELETE RESTRICT,
  CONSTRAINT id_scan_upload_sessions_key_prefix
    CHECK (
      left(object_key, 3 + length(organization_id)) = 'o/' || organization_id || '/'
      AND position('..' IN object_key) = 0
    ),
  CONSTRAINT id_scan_upload_sessions_staging_prefix
    CHECK (
      left(staging_object_key, 9 + length(organization_id)) = 'staging/' || organization_id || '/'
      AND position('..' IN staging_object_key) = 0
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS id_scan_upload_sessions_idempotency_idx
ON public.id_scan_upload_sessions (organization_id, user_id, idempotency_key)
WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS id_scan_upload_sessions_status_expires_idx
ON public.id_scan_upload_sessions (status, expires_at)
WHERE status IN ('pending', 'finalizing');

CREATE INDEX IF NOT EXISTS id_scan_upload_sessions_org_status_idx
ON public.id_scan_upload_sessions (organization_id, status);

CREATE TABLE IF NOT EXISTS public.id_scan_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL,
  actor_id uuid,
  actor_role text NOT NULL,
  action text NOT NULL CHECK (action IN (
    'upload_reserved', 'upload_finalized', 'upload_failed', 'upload_cancelled',
    'upload_expired', 'upload_rejected_quota', 'metadata_listed',
    'download_authorized', 'download_denied', 'access_denied',
    'legal_hold_enabled', 'legal_hold_cleared', 'retention_updated',
    'delete_requested', 'delete_blocked_legal_hold',
    'storage_delete_failed', 'deleted'
  )),
  id_scan_id uuid,
  client_id uuid,
  request_id text,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS id_scan_audit_logs_org_created_idx
ON public.id_scan_audit_logs (organization_id, created_at DESC);

CREATE INDEX IF NOT EXISTS id_scan_audit_logs_scan_created_idx
ON public.id_scan_audit_logs (organization_id, id_scan_id, created_at DESC);

-- ---------------------------------------------------------------------------
-- Immutability, legal-hold guard, no-hard-delete & append-only audit triggers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.guard_client_id_scan_immutability()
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
    RAISE EXCEPTION 'ID scan immutable fields cannot be modified.' USING ERRCODE = '42501';
  END IF;

  IF OLD.legal_hold = true AND NEW.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Cannot delete an ID scan while legal hold is active.' USING ERRCODE = '42501';
  END IF;

  IF (OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NULL)
    OR (OLD.storage_deleted_at IS NOT NULL AND NEW.storage_deleted_at IS NULL)
  THEN
    RAISE EXCEPTION 'Deleted ID scan cannot be restored.' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS client_id_scans_guard_immutability ON public.client_id_scans;
CREATE TRIGGER client_id_scans_guard_immutability
BEFORE UPDATE ON public.client_id_scans
FOR EACH ROW
EXECUTE FUNCTION public.guard_client_id_scan_immutability();

CREATE OR REPLACE FUNCTION public.guard_client_id_scan_no_hard_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  RAISE EXCEPTION 'Hard delete of ID scan tombstone rows is forbidden.' USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS client_id_scans_guard_no_hard_delete ON public.client_id_scans;
CREATE TRIGGER client_id_scans_guard_no_hard_delete
BEFORE DELETE ON public.client_id_scans
FOR EACH ROW
EXECUTE FUNCTION public.guard_client_id_scan_no_hard_delete();

CREATE OR REPLACE FUNCTION public.guard_id_scan_session_immutability()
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
      OR NEW.id_scan_id IS DISTINCT FROM OLD.id_scan_id
      OR NEW.provider_id IS DISTINCT FROM OLD.provider_id
      OR NEW.provider_type IS DISTINCT FROM OLD.provider_type
      OR NEW.storage_class IS DISTINCT FROM OLD.storage_class
      OR NEW.bucket_key IS DISTINCT FROM OLD.bucket_key
      OR NEW.object_key IS DISTINCT FROM OLD.object_key
      OR NEW.staging_object_key IS DISTINCT FROM OLD.staging_object_key
    THEN
      RAISE EXCEPTION 'Active or completed ID scan upload session is immutable.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS id_scan_upload_sessions_guard_immutability ON public.id_scan_upload_sessions;
CREATE TRIGGER id_scan_upload_sessions_guard_immutability
BEFORE UPDATE ON public.id_scan_upload_sessions
FOR EACH ROW
EXECUTE FUNCTION public.guard_id_scan_session_immutability();

CREATE OR REPLACE FUNCTION public.guard_id_scan_audit_append_only()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  RAISE EXCEPTION 'ID scan audit logs are append-only.' USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS id_scan_audit_logs_append_only ON public.id_scan_audit_logs;
CREATE TRIGGER id_scan_audit_logs_append_only
BEFORE UPDATE OR DELETE ON public.id_scan_audit_logs
FOR EACH ROW
EXECUTE FUNCTION public.guard_id_scan_audit_append_only();

DROP TRIGGER IF EXISTS id_scan_audit_logs_no_truncate ON public.id_scan_audit_logs;
CREATE TRIGGER id_scan_audit_logs_no_truncate
BEFORE TRUNCATE ON public.id_scan_audit_logs
EXECUTE FUNCTION public.guard_id_scan_audit_append_only();

-- ---------------------------------------------------------------------------
-- D11: Zero direct client access (4 layers: REVOKE, GRANT service_role, RLS ON,
-- explicit deny-all policy). Never added to supabase_realtime.
-- ---------------------------------------------------------------------------

ALTER TABLE public.client_id_scans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.id_scan_upload_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.id_scan_audit_logs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.client_id_scans FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.id_scan_upload_sessions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.id_scan_audit_logs FROM PUBLIC, anon, authenticated;

GRANT ALL ON TABLE public.client_id_scans TO service_role;
GRANT ALL ON TABLE public.id_scan_upload_sessions TO service_role;
GRANT ALL ON TABLE public.id_scan_audit_logs TO service_role;

DROP POLICY IF EXISTS "block_all_client_access_client_id_scans" ON public.client_id_scans;
CREATE POLICY "block_all_client_access_client_id_scans"
ON public.client_id_scans FOR ALL TO public USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "block_all_client_access_id_scan_upload_sessions" ON public.id_scan_upload_sessions;
CREATE POLICY "block_all_client_access_id_scan_upload_sessions"
ON public.id_scan_upload_sessions FOR ALL TO public USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "block_all_client_access_id_scan_audit_logs" ON public.id_scan_audit_logs;
CREATE POLICY "block_all_client_access_id_scan_audit_logs"
ON public.id_scan_audit_logs FOR ALL TO public USING (false) WITH CHECK (false);

-- ---------------------------------------------------------------------------
-- Service-role RPCs (every actor RPC enforces assert_actor_is_shop_privileged)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.id_scan_expire_sessions(p_organization_id text DEFAULT NULL)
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
    FROM public.id_scan_upload_sessions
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
      SELECT id, organization_id, user_id, id_scan_id, client_id, expected_size_bytes
      FROM public.id_scan_upload_sessions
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
      UPDATE public.id_scan_upload_sessions
      SET status = 'expired',
          finalizing_token = NULL,
          finalizing_started_at = NULL,
          failure_reason = 'ID scan upload session expired before it was finalized.',
          updated_at = now()
      WHERE id = sess.id;

      release_total := release_total + sess.expected_size_bytes;

      INSERT INTO public.id_scan_audit_logs (
        organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
      ) VALUES (
        sess.organization_id, sess.user_id, 'system', 'upload_expired', sess.id_scan_id, sess.client_id,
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

CREATE OR REPLACE FUNCTION public.id_scan_reserve_upload(
  p_organization_id text,
  p_actor_id uuid,
  p_client_id uuid,
  p_id_scan_id uuid,
  p_object_key text,
  p_staging_object_key text,
  p_id_document_type text,
  p_scan_side text,
  p_content_type text,
  p_expected_size_bytes bigint,
  p_idempotency_key text,
  p_request_fingerprint text,
  p_expires_at timestamptz,
  p_retention_expires_at timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  prov public.storage_providers%ROWTYPE;
  existing public.id_scan_upload_sessions%ROWTYPE;
  client_deleted boolean;
  session_id uuid;
  active_count integer;
  clean_idem text;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  IF p_id_document_type NOT IN ('government_id', 'drivers_license', 'passport', 'state_id', 'military_id', 'other_official_id') THEN
    RAISE EXCEPTION 'Invalid ID document type.' USING ERRCODE = '22023';
  END IF;
  IF p_scan_side NOT IN ('front', 'back', 'single') THEN
    RAISE EXCEPTION 'Invalid scan side.' USING ERRCODE = '22023';
  END IF;
  IF p_content_type NOT IN ('image/jpeg', 'image/png', 'image/webp') THEN
    RAISE EXCEPTION 'Only JPEG, PNG, and WebP images are allowed for ID scans.' USING ERRCODE = '22023';
  END IF;
  IF p_expected_size_bytes IS NULL OR p_expected_size_bytes <= 0 OR p_expected_size_bytes > 10485760 THEN
    RAISE EXCEPTION 'ID scan size must be between 1 byte and 10 MiB.' USING ERRCODE = '22023';
  END IF;
  IF p_expires_at IS NULL OR p_expires_at <= now() THEN
    RAISE EXCEPTION 'Upload expiry must be in the future.' USING ERRCODE = '22023';
  END IF;
  IF p_object_key IS NULL
    OR left(p_object_key, 3 + length(p_organization_id)) <> 'o/' || p_organization_id || '/'
    OR position('..' IN p_object_key) > 0
  THEN
    RAISE EXCEPTION 'Invalid ID scan object key.' USING ERRCODE = '22023';
  END IF;
  IF p_staging_object_key IS NULL
    OR left(p_staging_object_key, 9 + length(p_organization_id)) <> 'staging/' || p_organization_id || '/'
    OR position('..' IN p_staging_object_key) > 0
  THEN
    RAISE EXCEPTION 'Invalid staging object key.' USING ERRCODE = '22023';
  END IF;

  PERFORM public.id_scan_expire_sessions(p_organization_id);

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

  -- D6: Reject new uploads for missing, cross-org, or soft-deleted clients.
  SELECT COALESCE(c.is_deleted, false) INTO client_deleted
  FROM public.clients c
  WHERE c.id = p_client_id AND c.org_id = p_organization_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'client_not_found');
  END IF;
  IF client_deleted THEN
    RETURN jsonb_build_object('status', 'client_deleted');
  END IF;

  -- Server-side active route resolution strictly for storage_class = 'id_scan'.
  SELECT * INTO prov
  FROM public.storage_providers
  WHERE organization_id = p_organization_id
    AND storage_class = 'id_scan'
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
    FROM public.id_scan_upload_sessions s
    WHERE s.organization_id = p_organization_id
      AND s.user_id = p_actor_id
      AND s.idempotency_key = clean_idem
    FOR UPDATE;

    IF FOUND THEN
      IF existing.request_fingerprint IS DISTINCT FROM p_request_fingerprint THEN
        RETURN jsonb_build_object('status', 'idempotency_conflict');
      END IF;
      IF existing.status = 'completed' THEN
        RETURN jsonb_build_object('status', 'completed', 'session_id', existing.id, 'id_scan_id', existing.id_scan_id);
      END IF;
      IF existing.status = 'finalizing' THEN
        RETURN jsonb_build_object('status', 'finalizing', 'session_id', existing.id, 'id_scan_id', existing.id_scan_id);
      END IF;
      IF existing.status = 'pending' AND existing.expires_at > now() THEN
        RETURN jsonb_build_object(
          'status', 'idempotent',
          'session_id', existing.id,
          'id_scan_id', existing.id_scan_id,
          'provider_id', existing.provider_id,
          'provider_type', existing.provider_type,
          'bucket_key', existing.bucket_key,
          'object_key', existing.object_key,
          'staging_object_key', existing.staging_object_key,
          'id_document_type', existing.id_document_type,
          'scan_side', existing.scan_side,
          'content_type', existing.content_type,
          'expected_size_bytes', existing.expected_size_bytes,
          'expires_at', existing.expires_at
        );
      END IF;
      session_id := existing.id;
    END IF;
  END IF;

  SELECT count(*) INTO active_count
  FROM public.id_scan_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'finalizing')
    AND expires_at > now();

  IF active_count >= 25 THEN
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
    INSERT INTO public.id_scan_upload_sessions (
      organization_id, client_id, user_id,
      provider_id, provider_type, storage_class, bucket_key,
      id_scan_id, object_key, staging_object_key,
      id_document_type, scan_side, content_type, expected_size_bytes,
      retention_expires_at, idempotency_key, request_fingerprint, expires_at
    ) VALUES (
      p_organization_id, p_client_id, p_actor_id,
      prov.id, prov.provider_type, 'id_scan', prov.bucket_key,
      p_id_scan_id, p_object_key, p_staging_object_key,
      p_id_document_type, p_scan_side, p_content_type, p_expected_size_bytes,
      p_retention_expires_at, clean_idem, p_request_fingerprint, p_expires_at
    )
    RETURNING id INTO session_id;
  ELSE
    UPDATE public.id_scan_upload_sessions
    SET client_id = p_client_id,
        provider_id = prov.id,
        provider_type = prov.provider_type,
        bucket_key = prov.bucket_key,
        id_scan_id = p_id_scan_id,
        object_key = p_object_key,
        staging_object_key = p_staging_object_key,
        id_document_type = p_id_document_type,
        scan_side = p_scan_side,
        content_type = p_content_type,
        expected_size_bytes = p_expected_size_bytes,
        actual_size_bytes = NULL,
        retention_expires_at = p_retention_expires_at,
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

  -- Lock order step 4: audit insert (zero keys/filenames/URLs/ID numbers).
  INSERT INTO public.id_scan_audit_logs (
    organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin', 'upload_reserved', p_id_scan_id, p_client_id,
    jsonb_build_object(
      'session_id', session_id,
      'id_document_type', p_id_document_type,
      'scan_side', p_scan_side,
      'content_type', p_content_type,
      'expected_size_bytes', p_expected_size_bytes
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'session_id', session_id,
    'id_scan_id', p_id_scan_id,
    'provider_id', prov.id,
    'provider_type', prov.provider_type,
    'bucket_key', prov.bucket_key,
    'object_key', p_object_key,
    'staging_object_key', p_staging_object_key,
    'id_document_type', p_id_document_type,
    'scan_side', p_scan_side,
    'content_type', p_content_type,
    'expected_size_bytes', p_expected_size_bytes,
    'expires_at', p_expires_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_begin_finalize(
  p_session_id uuid,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.id_scan_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  claim_token uuid;
BEGIN
  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id;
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
  FROM public.id_scan_upload_sessions
  WHERE id = p_session_id
  FOR UPDATE;

  IF s.status = 'completed' THEN
    RETURN jsonb_build_object(
      'status', 'completed',
      'id_scan_id', s.id_scan_id,
      'actual_size_bytes', COALESCE(s.actual_size_bytes, s.expected_size_bytes)
    );
  END IF;

  IF s.expires_at <= now() AND s.status IN ('pending', 'finalizing') THEN
    PERFORM public.id_scan_expire_sessions(s.organization_id);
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
  UPDATE public.id_scan_upload_sessions
  SET status = 'finalizing',
      finalizing_token = claim_token,
      finalizing_started_at = now(),
      updated_at = now()
  WHERE id = s.id;

  RETURN jsonb_build_object('status', 'claimed', 'finalizing_token', claim_token);
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_release_finalize_lock(
  p_session_id uuid,
  p_finalizing_token uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.id_scan_upload_sessions%ROWTYPE;
BEGIN
  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id FOR UPDATE;
  IF s.status = 'finalizing' AND s.finalizing_token = p_finalizing_token THEN
    UPDATE public.id_scan_upload_sessions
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

CREATE OR REPLACE FUNCTION public.id_scan_finalize_upload(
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
  s public.id_scan_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  new_reserved bigint;
  new_used bigint;
BEGIN
  IF p_actual_size_bytes IS NULL OR p_actual_size_bytes <= 0 OR p_actual_size_bytes > 10485760 THEN
    RAISE EXCEPTION 'Invalid actual ID scan size.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id;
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

  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id FOR UPDATE;
  IF s.status = 'completed' THEN
    RETURN jsonb_build_object('status', 'completed', 'id_scan_id', s.id_scan_id, 'already_finalized', true);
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

    UPDATE public.id_scan_upload_sessions
    SET status = 'failed',
        finalizing_token = NULL,
        finalizing_started_at = NULL,
        failure_reason = 'Verified ID scan size exceeds the remaining storage quota.',
        actual_size_bytes = p_actual_size_bytes,
        updated_at = now()
    WHERE id = s.id;

    INSERT INTO public.id_scan_audit_logs (
      organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
    ) VALUES (
      s.organization_id, p_actor_id, 'admin', 'upload_rejected_quota', s.id_scan_id, s.client_id,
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

  INSERT INTO public.client_id_scans (
    id, organization_id, client_id, uploaded_by,
    provider_id, provider_type, storage_class, bucket_key,
    object_key, id_document_type, scan_side, content_type,
    file_size_bytes, sha256_hex, status, retention_expires_at,
    legal_hold, created_at, updated_at
  ) VALUES (
    s.id_scan_id, s.organization_id, s.client_id, s.user_id,
    s.provider_id, s.provider_type, s.storage_class, s.bucket_key,
    s.object_key, s.id_document_type, s.scan_side, s.content_type,
    p_actual_size_bytes, p_sha256_hex, 'active', s.retention_expires_at,
    false, now(), now()
  );

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = new_used,
      storage_reserved_bytes = new_reserved,
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.id_scan_upload_sessions
  SET status = 'completed',
      finalizing_token = NULL,
      finalizing_started_at = NULL,
      actual_size_bytes = p_actual_size_bytes,
      failure_reason = NULL,
      finalized_at = now(),
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.id_scan_audit_logs (
    organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
  ) VALUES (
    s.organization_id, p_actor_id, 'admin', 'upload_finalized', s.id_scan_id, s.client_id,
    jsonb_build_object(
      'session_id', s.id,
      'id_document_type', s.id_document_type,
      'scan_side', s.scan_side,
      'content_type', s.content_type,
      'file_size_bytes', p_actual_size_bytes
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'id_scan_id', s.id_scan_id,
    'client_id', s.client_id,
    'id_document_type', s.id_document_type,
    'scan_side', s.scan_side,
    'content_type', s.content_type,
    'file_size_bytes', p_actual_size_bytes,
    'retention_expires_at', s.retention_expires_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_fail_upload(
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
  s public.id_scan_upload_sessions%ROWTYPE;
  clean_reason text;
BEGIN
  IF p_status NOT IN ('failed', 'cancelled') THEN
    RAISE EXCEPTION 'Invalid failure status.' USING ERRCODE = '22023';
  END IF;

  clean_reason := left(COALESCE(NULLIF(btrim(p_reason), ''), 'Upload failed.'), 500);

  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  IF p_actor_id IS NOT NULL THEN
    PERFORM public.assert_actor_is_shop_privileged(p_actor_id, s.organization_id);
  END IF;

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  SELECT * INTO s FROM public.id_scan_upload_sessions WHERE id = p_session_id FOR UPDATE;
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

  UPDATE public.id_scan_upload_sessions
  SET status = p_status,
      finalizing_token = NULL,
      finalizing_started_at = NULL,
      failure_reason = clean_reason,
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.id_scan_audit_logs (
    organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
  ) VALUES (
    s.organization_id, COALESCE(p_actor_id, s.user_id),
    CASE WHEN p_actor_id IS NULL THEN 'system' ELSE 'admin' END,
    CASE WHEN p_status = 'cancelled' THEN 'upload_cancelled' ELSE 'upload_failed' END,
    s.id_scan_id, s.client_id,
    jsonb_build_object('session_id', s.id, 'reason', clean_reason, 'released_bytes', s.expected_size_bytes)
  );

  RETURN jsonb_build_object('status', 'ok', 'session_status', p_status, 'released_bytes', s.expected_size_bytes);
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_begin_delete(
  p_id_scan_id uuid,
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
  s public.client_id_scans%ROWTYPE;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO s
  FROM public.client_id_scans
  WHERE id = p_id_scan_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  IF s.status = 'deleted' THEN
    RETURN jsonb_build_object('status', 'already_deleted', 'released_bytes', 0);
  END IF;

  IF s.legal_hold = true THEN
    INSERT INTO public.id_scan_audit_logs (
      organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
    ) VALUES (
      p_organization_id, p_actor_id, 'admin', 'delete_blocked_legal_hold', s.id, s.client_id,
      jsonb_build_object('reason', 'legal_hold_active')
    );
    RETURN jsonb_build_object('status', 'legal_hold_active');
  END IF;

  IF s.status = 'active' THEN
    UPDATE public.client_id_scans
    SET status = 'pending_storage_delete',
        deleted_at = now(),
        deleted_by = p_actor_id,
        delete_reason = left(COALESCE(NULLIF(btrim(COALESCE(p_reason, '')), ''), 'Manual deletion'), 500),
        updated_at = now()
    WHERE id = s.id;

    INSERT INTO public.id_scan_audit_logs (
      organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
    ) VALUES (
      p_organization_id, p_actor_id, 'admin', 'delete_requested', s.id, s.client_id,
      jsonb_build_object('file_size_bytes', s.file_size_bytes)
    );
  END IF;

  RETURN jsonb_build_object(
    'status', 'ready_to_delete',
    'id_scan_id', s.id,
    'provider_id', s.provider_id,
    'provider_type', s.provider_type,
    'bucket_key', s.bucket_key,
    'object_key', s.object_key,
    'file_size_bytes', s.file_size_bytes
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_confirm_storage_deleted(
  p_id_scan_id uuid,
  p_organization_id text,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.client_id_scans%ROWTYPE;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO s
  FROM public.client_id_scans
  WHERE id = p_id_scan_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  IF s.status = 'deleted' THEN
    RETURN jsonb_build_object('status', 'already_deleted', 'released_bytes', 0);
  END IF;

  IF s.status <> 'pending_storage_delete' THEN
    RETURN jsonb_build_object('status', 'invalid_state');
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = GREATEST(0, storage_used_bytes - s.file_size_bytes),
      updated_at = now()
  WHERE organization_id = p_organization_id;

  UPDATE public.client_id_scans
  SET status = 'deleted',
      storage_deleted_at = now(),
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.id_scan_audit_logs (
    organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin', 'deleted', s.id, s.client_id,
    jsonb_build_object('released_bytes', s.file_size_bytes)
  );

  RETURN jsonb_build_object('status', 'ok', 'released_bytes', s.file_size_bytes);
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_set_legal_hold(
  p_id_scan_id uuid,
  p_organization_id text,
  p_actor_id uuid,
  p_legal_hold boolean,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.client_id_scans%ROWTYPE;
  clean_reason text;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  clean_reason := left(btrim(COALESCE(p_reason, '')), 500);
  IF length(clean_reason) < 3 THEN
    RAISE EXCEPTION 'Legal hold reason must be at least 3 characters.' USING ERRCODE = '22023';
  END IF;

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO s
  FROM public.client_id_scans
  WHERE id = p_id_scan_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  IF s.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'invalid_state', 'scan_status', s.status);
  END IF;

  UPDATE public.client_id_scans
  SET legal_hold = p_legal_hold,
      legal_hold_reason = CASE WHEN p_legal_hold THEN clean_reason ELSE NULL END,
      legal_hold_set_at = CASE WHEN p_legal_hold THEN now() ELSE NULL END,
      legal_hold_set_by = CASE WHEN p_legal_hold THEN p_actor_id ELSE NULL END,
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.id_scan_audit_logs (
    organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin',
    CASE WHEN p_legal_hold THEN 'legal_hold_enabled' ELSE 'legal_hold_cleared' END,
    s.id, s.client_id,
    jsonb_build_object('reason', clean_reason)
  );

  RETURN jsonb_build_object('status', 'ok', 'id_scan_id', s.id, 'legal_hold', p_legal_hold);
END;
$$;

CREATE OR REPLACE FUNCTION public.id_scan_update_retention(
  p_id_scan_id uuid,
  p_organization_id text,
  p_actor_id uuid,
  p_retention_expires_at timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.client_id_scans%ROWTYPE;
BEGIN
  PERFORM public.assert_actor_is_shop_privileged(p_actor_id, p_organization_id);

  PERFORM 1 FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  SELECT * INTO s
  FROM public.client_id_scans
  WHERE id = p_id_scan_id AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  IF s.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'invalid_state', 'scan_status', s.status);
  END IF;

  UPDATE public.client_id_scans
  SET retention_expires_at = p_retention_expires_at,
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.id_scan_audit_logs (
    organization_id, actor_id, actor_role, action, id_scan_id, client_id, details
  ) VALUES (
    p_organization_id, p_actor_id, 'admin', 'retention_updated', s.id, s.client_id,
    jsonb_build_object('retention_expires_at', p_retention_expires_at)
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'id_scan_id', s.id,
    'retention_expires_at', p_retention_expires_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.id_scan_expire_sessions(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, bigint, text, text, timestamptz, timestamptz
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_begin_finalize(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_release_finalize_lock(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_finalize_upload(uuid, uuid, bigint, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_fail_upload(uuid, uuid, text, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_begin_delete(uuid, text, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_confirm_storage_deleted(uuid, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_set_legal_hold(uuid, text, uuid, boolean, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.id_scan_update_retention(uuid, text, uuid, timestamptz) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.id_scan_expire_sessions(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, bigint, text, text, timestamptz, timestamptz
) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_begin_finalize(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_release_finalize_lock(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_finalize_upload(uuid, uuid, bigint, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_fail_upload(uuid, uuid, text, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_begin_delete(uuid, text, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_confirm_storage_deleted(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_set_legal_hold(uuid, text, uuid, boolean, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.id_scan_update_retention(uuid, text, uuid, timestamptz) TO service_role;
