-- Media storage on Cloudflare R2 (shared platform-managed account).
--
-- Supabase stays the source of truth for organizations, users, provider
-- configuration, quotas, media metadata, upload authorization and audit logs.
-- R2 stores the actual binaries. The R2 access keys live only in Supabase Edge
-- Function secrets, never in these tables or in the Flutter app.
--
-- Initial platform configuration:
--   * Maximum active shops: 1 (platform_settings.max_active_shops)
--   * Initial shop storage quota: 5368709120 bytes (5 GiB)
--   * Storage provider: cloudflare_r2
--
-- All quota writes go through SECURITY DEFINER functions. Client users can
-- only read metadata rows for their own organization through RLS.

-- ---------------------------------------------------------------------------
-- Platform configuration (singleton row)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.platform_settings (
  id smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  max_active_shops integer NOT NULL DEFAULT 1 CHECK (max_active_shops >= 0),
  initial_storage_quota_bytes bigint NOT NULL DEFAULT 5368709120
    CHECK (initial_storage_quota_bytes >= 0),
  default_storage_provider text NOT NULL DEFAULT 'cloudflare_r2'
    CHECK (default_storage_provider IN ('cloudflare_r2', 'google_drive', 'onedrive', 's3_compatible')),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.platform_settings (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

-- Limit the number of active shops. The platform starts with one active shop
-- and no extra shops are created automatically. A platform admin can raise the
-- limit later with platform_update_platform_settings.
CREATE OR REPLACE FUNCTION public.enforce_max_active_shops()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  allowed integer;
  current_count integer;
BEGIN
  SELECT max_active_shops INTO allowed
  FROM public.platform_settings
  WHERE id = 1
  FOR UPDATE;

  IF allowed IS NULL THEN
    allowed := 1;
  END IF;

  SELECT count(*) INTO current_count FROM public.organizations;

  IF current_count >= allowed THEN
    RAISE EXCEPTION 'Maximum active shops reached (% of %). Raise the shop limit before adding another shop.',
      current_count, allowed
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS organizations_enforce_max_active_shops ON public.organizations;
CREATE TRIGGER organizations_enforce_max_active_shops
BEFORE INSERT ON public.organizations
FOR EACH ROW
EXECUTE FUNCTION public.enforce_max_active_shops();

-- ---------------------------------------------------------------------------
-- Storage provider configuration per organization
-- ---------------------------------------------------------------------------

-- Provider configuration must never contain credentials. This helper walks
-- nested objects and arrays and matches secret-like key names regardless of
-- case, so non-secret settings (bucket, region, endpoint) are still allowed.
CREATE OR REPLACE FUNCTION public.storage_config_has_secret_key(p_config jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  entry_key text;
  entry_value jsonb;
BEGIN
  IF p_config IS NULL THEN
    RETURN false;
  END IF;
  IF jsonb_typeof(p_config) = 'object' THEN
    FOR entry_key, entry_value IN SELECT key, value FROM jsonb_each(p_config) LOOP
      IF lower(entry_key) = ANY (ARRAY[
          'access_key', 'access_key_id', 'secret', 'secret_key',
          'secret_access_key', 'password', 'passwd', 'token', 'credentials',
          'r2_access_key_id', 'r2_secret_access_key',
          'aws_access_key_id', 'aws_secret_access_key'
        ])
        OR lower(entry_key) LIKE '%secret%'
        OR lower(entry_key) LIKE '%password%'
        OR lower(entry_key) LIKE '%token%'
        OR lower(entry_key) LIKE '%credential%'
      THEN
        RETURN true;
      END IF;
      IF public.storage_config_has_secret_key(entry_value) THEN
        RETURN true;
      END IF;
    END LOOP;
  ELSIF jsonb_typeof(p_config) = 'array' THEN
    FOR entry_value IN SELECT value FROM jsonb_array_elements(p_config) LOOP
      IF public.storage_config_has_secret_key(entry_value) THEN
        RETURN true;
      END IF;
    END LOOP;
  END IF;
  RETURN false;
END;
$$;

CREATE TABLE IF NOT EXISTS public.storage_providers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  provider_type text NOT NULL
    CHECK (provider_type IN ('cloudflare_r2', 'google_drive', 'onedrive', 's3_compatible')),
  is_active boolean NOT NULL DEFAULT true,
  -- Non-secret settings only (for example bucket name or region).
  -- Access keys and secrets are stored in Edge Function secrets only.
  configuration jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT storage_providers_configuration_object
    CHECK (jsonb_typeof(configuration) = 'object'),
  CONSTRAINT storage_providers_configuration_no_secrets
    CHECK (NOT public.storage_config_has_secret_key(configuration))
);

CREATE UNIQUE INDEX IF NOT EXISTS storage_providers_one_active_per_org
ON public.storage_providers (organization_id)
WHERE is_active;

CREATE INDEX IF NOT EXISTS storage_providers_org_idx
ON public.storage_providers (organization_id);

-- ---------------------------------------------------------------------------
-- Organization storage accounting
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.organization_storage_usage (
  organization_id text PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  storage_quota_bytes bigint NOT NULL DEFAULT 5368709120
    CHECK (storage_quota_bytes >= 0),
  storage_used_bytes bigint NOT NULL DEFAULT 0
    CHECK (storage_used_bytes >= 0),
  storage_reserved_bytes bigint NOT NULL DEFAULT 0
    CHECK (storage_reserved_bytes >= 0),
  uploads_disabled boolean NOT NULL DEFAULT false,
  last_reconciled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- Media metadata (finalized objects only)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.media_objects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  uploaded_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  provider_id uuid REFERENCES public.storage_providers(id) ON DELETE SET NULL,
  object_key text NOT NULL UNIQUE,
  original_filename text NOT NULL DEFAULT '',
  content_type text NOT NULL,
  file_size_bytes bigint NOT NULL CHECK (file_size_bytes >= 0),
  media_category text NOT NULL
    CHECK (media_category IN ('portfolio', 'artist_portfolio', 'client_photo', 'appointment_image')),
  entity_id text,
  thumbnail_object_key text,
  thumbnail_size_bytes bigint NOT NULL DEFAULT 0
    CHECK (thumbnail_size_bytes >= 0),
  width integer CHECK (width IS NULL OR width > 0),
  height integer CHECK (height IS NULL OR height > 0),
  total_size_bytes bigint GENERATED ALWAYS AS (file_size_bytes + COALESCE(thumbnail_size_bytes, 0)) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT media_objects_key_prefix
    CHECK (left(object_key, 7 + length(organization_id)) = 'shops/' || organization_id || '/'),
  CONSTRAINT media_objects_thumbnail_key_prefix
    CHECK (
      thumbnail_object_key IS NULL
      OR left(thumbnail_object_key, 7 + length(organization_id)) = 'shops/' || organization_id || '/'
    )
);

CREATE INDEX IF NOT EXISTS media_objects_org_category_idx
ON public.media_objects (organization_id, media_category, created_at DESC);

CREATE INDEX IF NOT EXISTS media_objects_org_entity_idx
ON public.media_objects (organization_id, entity_id);

CREATE INDEX IF NOT EXISTS media_objects_uploaded_by_idx
ON public.media_objects (uploaded_by);

CREATE INDEX IF NOT EXISTS media_objects_provider_idx
ON public.media_objects (provider_id);

-- ---------------------------------------------------------------------------
-- Upload sessions: short-lived reservations and upload activity
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.media_upload_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  provider_id uuid REFERENCES public.storage_providers(id) ON DELETE SET NULL,
  media_id uuid NOT NULL UNIQUE,
  replaces_media_id uuid REFERENCES public.media_objects(id) ON DELETE SET NULL,
  object_key text NOT NULL,
  thumbnail_object_key text,
  original_filename text NOT NULL DEFAULT '',
  media_category text NOT NULL
    CHECK (media_category IN ('portfolio', 'artist_portfolio', 'client_photo', 'appointment_image')),
  entity_id text,
  content_type text NOT NULL,
  thumbnail_content_type text,
  expected_size_bytes bigint NOT NULL CHECK (expected_size_bytes > 0),
  expected_thumbnail_size_bytes bigint NOT NULL DEFAULT 0
    CHECK (expected_thumbnail_size_bytes >= 0),
  actual_size_bytes bigint CHECK (actual_size_bytes IS NULL OR actual_size_bytes >= 0),
  actual_thumbnail_size_bytes bigint
    CHECK (actual_thumbnail_size_bytes IS NULL OR actual_thumbnail_size_bytes >= 0),
  width integer CHECK (width IS NULL OR width > 0),
  height integer CHECK (height IS NULL OR height > 0),
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'uploaded', 'completed', 'failed', 'expired', 'cancelled')),
  failure_reason text,
  idempotency_key text,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  finalized_at timestamptz,
  CONSTRAINT media_upload_sessions_key_prefix
    CHECK (left(object_key, 7 + length(organization_id)) = 'shops/' || organization_id || '/'),
  CONSTRAINT media_upload_sessions_thumbnail_key_prefix
    CHECK (
      thumbnail_object_key IS NULL
      OR left(thumbnail_object_key, 7 + length(organization_id)) = 'shops/' || organization_id || '/'
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS media_upload_sessions_idempotency_idx
ON public.media_upload_sessions (organization_id, user_id, idempotency_key)
WHERE idempotency_key IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS media_upload_sessions_active_replacement_idx
ON public.media_upload_sessions (replaces_media_id)
WHERE replaces_media_id IS NOT NULL AND status IN ('pending', 'uploaded');

CREATE INDEX IF NOT EXISTS media_upload_sessions_status_expires_idx
ON public.media_upload_sessions (status, expires_at);

CREATE INDEX IF NOT EXISTS media_upload_sessions_org_created_idx
ON public.media_upload_sessions (organization_id, created_at DESC);

CREATE INDEX IF NOT EXISTS media_upload_sessions_org_status_idx
ON public.media_upload_sessions (organization_id, status);

-- ---------------------------------------------------------------------------
-- Audit log for security-relevant storage operations
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.storage_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text,
  actor_id uuid,
  actor_role text,
  action text NOT NULL,
  media_id uuid,
  object_key text,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS storage_audit_logs_org_created_idx
ON public.storage_audit_logs (organization_id, created_at DESC);

CREATE INDEX IF NOT EXISTS storage_audit_logs_created_idx
ON public.storage_audit_logs (created_at DESC);

-- ---------------------------------------------------------------------------
-- New organizations start with a quota row and an active provider row
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.initialize_organization_storage()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  quota bigint;
  provider text;
BEGIN
  SELECT initial_storage_quota_bytes, default_storage_provider
  INTO quota, provider
  FROM public.platform_settings
  WHERE id = 1;

  quota := COALESCE(quota, 5368709120);
  provider := COALESCE(provider, 'cloudflare_r2');

  INSERT INTO public.organization_storage_usage (organization_id, storage_quota_bytes)
  VALUES (NEW.id, quota)
  ON CONFLICT (organization_id) DO NOTHING;

  INSERT INTO public.storage_providers (organization_id, provider_type, is_active, configuration)
  SELECT NEW.id, provider, true, '{}'::jsonb
  WHERE NOT EXISTS (
    SELECT 1 FROM public.storage_providers sp
    WHERE sp.organization_id = NEW.id AND sp.is_active
  );

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS organizations_initialize_storage ON public.organizations;
CREATE TRIGGER organizations_initialize_storage
AFTER INSERT ON public.organizations
FOR EACH ROW
EXECUTE FUNCTION public.initialize_organization_storage();

-- Backfill storage rows for shops that already exist (for example the initial
-- shop on production). No new shops are created here.
INSERT INTO public.organization_storage_usage (organization_id, storage_quota_bytes)
SELECT o.id, COALESCE(ps.initial_storage_quota_bytes, 5368709120)
FROM public.organizations o
LEFT JOIN public.platform_settings ps ON ps.id = 1
ON CONFLICT (organization_id) DO NOTHING;

INSERT INTO public.storage_providers (organization_id, provider_type, is_active, configuration)
SELECT o.id, COALESCE(ps.default_storage_provider, 'cloudflare_r2'), true, '{}'::jsonb
FROM public.organizations o
LEFT JOIN public.platform_settings ps ON ps.id = 1
WHERE NOT EXISTS (
  SELECT 1 FROM public.storage_providers sp
  WHERE sp.organization_id = o.id AND sp.is_active
);

-- ---------------------------------------------------------------------------
-- Helper functions
-- ---------------------------------------------------------------------------

-- Returns ok, warning (>= 80%), critical (>= 90%) or full (>= 100%).
CREATE OR REPLACE FUNCTION public.storage_warning_level(p_used bigint, p_quota bigint)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN COALESCE(p_quota, 0) <= 0 OR COALESCE(p_used, 0) >= p_quota THEN 'full'
    WHEN p_used::numeric * 100 >= p_quota::numeric * 90 THEN 'critical'
    WHEN p_used::numeric * 100 >= p_quota::numeric * 80 THEN 'warning'
    ELSE 'ok'
  END;
$$;

-- Expire stale upload reservations and release their reserved bytes. Used by
-- the Edge Function cleanup action and before every new reservation so an
-- abandoned upload cannot block the quota forever.
CREATE OR REPLACE FUNCTION public.media_expire_sessions(p_organization_id text DEFAULT NULL)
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
    FROM public.media_upload_sessions
    WHERE status IN ('pending', 'uploaded')
      AND expires_at <= now()
      AND (p_organization_id IS NULL OR organization_id = p_organization_id)
    ORDER BY organization_id
  LOOP
    PERFORM 1
    FROM public.organization_storage_usage
    WHERE organization_id = org.organization_id
    FOR UPDATE;

    release_total := 0;

    FOR sess IN
      SELECT id, organization_id, user_id, media_id,
             expected_size_bytes + expected_thumbnail_size_bytes AS reserved_bytes
      FROM public.media_upload_sessions
      WHERE organization_id = org.organization_id
        AND status IN ('pending', 'uploaded')
        AND expires_at <= now()
      FOR UPDATE
    LOOP
      UPDATE public.media_upload_sessions
      SET status = 'expired',
          failure_reason = 'Upload session expired before it was finalized.',
          updated_at = now()
      WHERE id = sess.id;

      release_total := release_total + sess.reserved_bytes;

      INSERT INTO public.storage_audit_logs (
        organization_id, actor_id, actor_role, action, media_id, details
      ) VALUES (
        sess.organization_id, sess.user_id, 'system', 'upload_expired', sess.media_id,
        jsonb_build_object('session_id', sess.id, 'released_bytes', sess.reserved_bytes)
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

-- ---------------------------------------------------------------------------
-- Reserve quota for one upload (called by the media-storage Edge Function
-- with the service role after the server verified the caller and the sizes).
--
-- Locks the organization usage row so concurrent reservations cannot exceed
-- the quota. Idempotency keys make retries return the same session without
-- reserving twice. Replacement uploads count the old object as released for
-- the quota check and keep the old object until the new one is finalized.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_reserve_upload(
  p_organization_id text,
  p_user_id uuid,
  p_provider_id uuid,
  p_media_id uuid,
  p_object_key text,
  p_thumbnail_object_key text,
  p_original_filename text,
  p_media_category text,
  p_entity_id text,
  p_content_type text,
  p_thumbnail_content_type text,
  p_expected_size_bytes bigint,
  p_expected_thumbnail_size_bytes bigint,
  p_width integer,
  p_height integer,
  p_idempotency_key text,
  p_expires_at timestamptz,
  p_replaces_media_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  existing public.media_upload_sessions%ROWTYPE;
  old_media public.media_objects%ROWTYPE;
  session_id uuid;
  expected_total bigint;
  old_total bigint := 0;
  requested_bytes bigint;
BEGIN
  IF p_organization_id IS NULL OR btrim(p_organization_id) = '' THEN
    RAISE EXCEPTION 'Organization is required.' USING ERRCODE = '22023';
  END IF;
  IF p_expected_size_bytes IS NULL OR p_expected_size_bytes <= 0
    OR p_expected_thumbnail_size_bytes IS NULL OR p_expected_thumbnail_size_bytes < 0
  THEN
    RAISE EXCEPTION 'Expected upload sizes are invalid.' USING ERRCODE = '22023';
  END IF;
  IF p_expires_at IS NULL OR p_expires_at <= now() THEN
    RAISE EXCEPTION 'Upload session expiry must be in the future.' USING ERRCODE = '22023';
  END IF;
  IF p_object_key IS NULL
    OR left(p_object_key, 7 + length(p_organization_id)) <> 'shops/' || p_organization_id || '/'
    OR position('..' IN p_object_key) > 0
  THEN
    RAISE EXCEPTION 'Invalid object key.' USING ERRCODE = '22023';
  END IF;
  IF p_thumbnail_object_key IS NULL
    OR left(p_thumbnail_object_key, 7 + length(p_organization_id)) <> 'shops/' || p_organization_id || '/'
    OR position('..' IN p_thumbnail_object_key) > 0
  THEN
    RAISE EXCEPTION 'Invalid thumbnail object key.' USING ERRCODE = '22023';
  END IF;

  PERFORM public.media_expire_sessions(p_organization_id);

  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  expected_total := p_expected_size_bytes + p_expected_thumbnail_size_bytes;

  IF p_idempotency_key IS NOT NULL AND btrim(p_idempotency_key) <> '' THEN
    SELECT * INTO existing
    FROM public.media_upload_sessions s
    WHERE s.organization_id = p_organization_id
      AND s.user_id = p_user_id
      AND s.idempotency_key = p_idempotency_key
    FOR UPDATE;

    IF FOUND THEN
      IF existing.status = 'completed' THEN
        RETURN jsonb_build_object(
          'status', 'completed',
          'session_id', existing.id,
          'media_id', existing.media_id
        );
      END IF;

      IF existing.status IN ('pending', 'uploaded') AND existing.expires_at > now() THEN
        RETURN jsonb_build_object(
          'status', 'idempotent',
          'session_id', existing.id,
          'media_id', existing.media_id,
          'provider_id', existing.provider_id,
          'object_key', existing.object_key,
          'thumbnail_object_key', existing.thumbnail_object_key,
          'original_filename', existing.original_filename,
          'media_category', existing.media_category,
          'entity_id', existing.entity_id,
          'content_type', existing.content_type,
          'thumbnail_content_type', existing.thumbnail_content_type,
          'expected_size_bytes', existing.expected_size_bytes,
          'expected_thumbnail_size_bytes', existing.expected_thumbnail_size_bytes,
          'replaces_media_id', existing.replaces_media_id,
          'expires_at', existing.expires_at
        );
      END IF;

      -- A failed, expired or cancelled session can be retried with the same
      -- idempotency key. The row is reused and reserved again below.
      session_id := existing.id;
    END IF;
  END IF;

  IF u.uploads_disabled THEN
    RETURN jsonb_build_object(
      'status', 'uploads_disabled',
      'quota_bytes', u.storage_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', u.storage_reserved_bytes
    );
  END IF;

  IF p_replaces_media_id IS NOT NULL THEN
    SELECT * INTO old_media
    FROM public.media_objects m
    WHERE m.id = p_replaces_media_id
      AND m.organization_id = p_organization_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RETURN jsonb_build_object('status', 'replacement_not_found');
    END IF;

    old_total := old_media.total_size_bytes;

    IF EXISTS (
      SELECT 1
      FROM public.media_upload_sessions s
      WHERE s.replaces_media_id = p_replaces_media_id
        AND s.status IN ('pending', 'uploaded')
        AND s.id IS DISTINCT FROM session_id
    ) THEN
      RETURN jsonb_build_object('status', 'replacement_in_progress');
    END IF;
  END IF;

  requested_bytes := expected_total;

  IF u.storage_used_bytes + u.storage_reserved_bytes - old_total + requested_bytes
      > u.storage_quota_bytes
  THEN
    RETURN jsonb_build_object(
      'status', 'quota_exceeded',
      'quota_bytes', u.storage_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', u.storage_reserved_bytes,
      'requested_bytes', requested_bytes,
      'replace_release_bytes', old_total,
      'warning_level', public.storage_warning_level(u.storage_used_bytes, u.storage_quota_bytes)
    );
  END IF;

  IF session_id IS NULL THEN
    INSERT INTO public.media_upload_sessions (
      organization_id, user_id, provider_id, media_id, replaces_media_id,
      object_key, thumbnail_object_key, original_filename, media_category,
      entity_id, content_type, thumbnail_content_type,
      expected_size_bytes, expected_thumbnail_size_bytes,
      width, height, idempotency_key, expires_at
    ) VALUES (
      p_organization_id, p_user_id, p_provider_id, p_media_id, p_replaces_media_id,
      p_object_key, p_thumbnail_object_key, p_original_filename, p_media_category,
      p_entity_id, p_content_type, p_thumbnail_content_type,
      p_expected_size_bytes, p_expected_thumbnail_size_bytes,
      p_width, p_height, NULLIF(btrim(COALESCE(p_idempotency_key, '')), ''), p_expires_at
    )
    RETURNING id INTO session_id;
  ELSE
    UPDATE public.media_upload_sessions
    SET provider_id = p_provider_id,
        media_id = p_media_id,
        replaces_media_id = p_replaces_media_id,
        object_key = p_object_key,
        thumbnail_object_key = p_thumbnail_object_key,
        original_filename = p_original_filename,
        media_category = p_media_category,
        entity_id = p_entity_id,
        content_type = p_content_type,
        thumbnail_content_type = p_thumbnail_content_type,
        expected_size_bytes = p_expected_size_bytes,
        expected_thumbnail_size_bytes = p_expected_thumbnail_size_bytes,
        actual_size_bytes = NULL,
        actual_thumbnail_size_bytes = NULL,
        width = p_width,
        height = p_height,
        status = 'pending',
        failure_reason = NULL,
        expires_at = p_expires_at,
        updated_at = now(),
        finalized_at = NULL
    WHERE id = session_id;
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_reserved_bytes = storage_reserved_bytes + requested_bytes,
      updated_at = now()
  WHERE organization_id = p_organization_id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    p_organization_id, p_user_id, 'user', 'upload_reserved', p_media_id, p_object_key,
    jsonb_build_object(
      'session_id', session_id,
      'expected_size_bytes', p_expected_size_bytes,
      'expected_thumbnail_size_bytes', p_expected_thumbnail_size_bytes,
      'media_category', p_media_category,
      'replaces_media_id', p_replaces_media_id
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'session_id', session_id,
    'media_id', p_media_id,
    'provider_id', p_provider_id,
    'object_key', p_object_key,
    'thumbnail_object_key', p_thumbnail_object_key,
    'original_filename', p_original_filename,
    'media_category', p_media_category,
    'entity_id', p_entity_id,
    'content_type', p_content_type,
    'thumbnail_content_type', p_thumbnail_content_type,
    'expected_size_bytes', p_expected_size_bytes,
    'expected_thumbnail_size_bytes', p_expected_thumbnail_size_bytes,
    'replaces_media_id', p_replaces_media_id,
    'expires_at', p_expires_at
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Finalize an upload after the Edge Function verified the real object size
-- and content in R2. Releases the reservation, moves the actual size into
-- used bytes, creates the media record and removes a replaced object's record.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_finalize_upload(
  p_session_id uuid,
  p_actual_size_bytes bigint,
  p_actual_thumbnail_size_bytes bigint DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.media_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  u_locked boolean := false;
  old_media public.media_objects%ROWTYPE;
  old_total bigint := 0;
  actual_thumb bigint := COALESCE(p_actual_thumbnail_size_bytes, 0);
  actual_total bigint;
  new_used bigint;
  new_reserved bigint;
  old_key text;
  old_thumb_key text;
  media_row public.media_objects%ROWTYPE;
BEGIN
  IF p_actual_size_bytes IS NULL OR p_actual_size_bytes <= 0 OR actual_thumb < 0 THEN
    RAISE EXCEPTION 'Actual upload sizes are invalid.' USING ERRCODE = '22023';
  END IF;

  -- Always lock the usage row before the session row, matching the reserve
  -- and expire functions, so concurrent uploads cannot deadlock.
  SELECT * INTO s
  FROM public.media_upload_sessions
  WHERE id = p_session_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;
  u_locked := FOUND;

  IF NOT u_locked THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  SELECT * INTO s
  FROM public.media_upload_sessions
  WHERE id = p_session_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  IF s.status = 'completed' THEN
    RETURN jsonb_build_object(
      'status', 'completed',
      'media_id', s.media_id,
      'already_finalized', true,
      'replaced_object_keys', '[]'::jsonb
    );
  END IF;

  IF s.status NOT IN ('pending', 'uploaded') THEN
    RETURN jsonb_build_object(
      'status', 'invalid_state',
      'session_status', s.status
    );
  END IF;

  IF s.replaces_media_id IS NOT NULL THEN
    SELECT * INTO old_media
    FROM public.media_objects m
    WHERE m.id = s.replaces_media_id
      AND m.organization_id = s.organization_id
    FOR UPDATE;

    IF FOUND THEN
      old_total := old_media.total_size_bytes;
      old_key := old_media.object_key;
      old_thumb_key := old_media.thumbnail_object_key;
    END IF;
  END IF;

  actual_total := p_actual_size_bytes + actual_thumb;
  new_reserved := GREATEST(
    0,
    u.storage_reserved_bytes - (s.expected_size_bytes + s.expected_thumbnail_size_bytes)
  );
  new_used := u.storage_used_bytes - old_total + actual_total;

  -- The client may have uploaded a larger file than it reserved. The real
  -- verified size wins, and the upload is rejected if it no longer fits.
  IF new_used + new_reserved > u.storage_quota_bytes THEN
    UPDATE public.organization_storage_usage
    SET storage_reserved_bytes = new_reserved,
        updated_at = now()
    WHERE organization_id = s.organization_id;

    UPDATE public.media_upload_sessions
    SET status = 'failed',
        failure_reason = 'Verified upload size exceeds the remaining storage quota.',
        actual_size_bytes = p_actual_size_bytes,
        actual_thumbnail_size_bytes = actual_thumb,
        updated_at = now()
    WHERE id = s.id;

    INSERT INTO public.storage_audit_logs (
      organization_id, actor_id, actor_role, action, media_id, object_key, details
    ) VALUES (
      s.organization_id, s.user_id, 'user', 'upload_rejected_quota', s.media_id, s.object_key,
      jsonb_build_object(
        'session_id', s.id,
        'actual_size_bytes', p_actual_size_bytes,
        'actual_thumbnail_size_bytes', actual_thumb,
        'quota_bytes', u.storage_quota_bytes,
        'used_bytes', u.storage_used_bytes,
        'reserved_bytes', new_reserved
      )
    );

    RETURN jsonb_build_object(
      'status', 'quota_exceeded',
      'quota_bytes', u.storage_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', new_reserved,
      'actual_bytes', actual_total,
      'replace_release_bytes', old_total
    );
  END IF;

  IF old_key IS NOT NULL THEN
    DELETE FROM public.media_objects WHERE id = old_media.id;

    INSERT INTO public.storage_audit_logs (
      organization_id, actor_id, actor_role, action, media_id, object_key, details
    ) VALUES (
      s.organization_id, s.user_id, 'user', 'media_replaced', old_media.id, old_key,
      jsonb_build_object(
        'replaced_by_media_id', s.media_id,
        'released_bytes', old_total
      )
    );
  END IF;

  INSERT INTO public.media_objects (
    id, organization_id, uploaded_by, provider_id, object_key, original_filename,
    content_type, file_size_bytes, media_category, entity_id,
    thumbnail_object_key, thumbnail_size_bytes, width, height, created_at, updated_at
  ) VALUES (
    s.media_id, s.organization_id, s.user_id, s.provider_id, s.object_key, s.original_filename,
    s.content_type, p_actual_size_bytes, s.media_category, s.entity_id,
    CASE WHEN actual_thumb > 0 THEN s.thumbnail_object_key ELSE NULL END,
    actual_thumb, s.width, s.height, now(), now()
  )
  RETURNING * INTO media_row;

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = new_used,
      storage_reserved_bytes = new_reserved,
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.media_upload_sessions
  SET status = 'completed',
      actual_size_bytes = p_actual_size_bytes,
      actual_thumbnail_size_bytes = actual_thumb,
      failure_reason = NULL,
      finalized_at = now(),
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    s.organization_id, s.user_id, 'user', 'upload_finalized', s.media_id, s.object_key,
    jsonb_build_object(
      'session_id', s.id,
      'file_size_bytes', p_actual_size_bytes,
      'thumbnail_size_bytes', actual_thumb,
      'total_size_bytes', actual_total,
      'media_category', s.media_category,
      'replaces_media_id', s.replaces_media_id
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'media_id', s.media_id,
    'total_size_bytes', actual_total,
    'file_size_bytes', p_actual_size_bytes,
    'thumbnail_size_bytes', actual_thumb,
    'replaced_object_keys', jsonb_build_array(old_key, old_thumb_key)
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Fail, cancel or time out an upload session and release its reservation.
-- Idempotent: calling it again on a terminal session changes nothing.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_fail_upload(
  p_session_id uuid,
  p_reason text DEFAULT 'Upload failed.',
  p_status text DEFAULT 'failed'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.media_upload_sessions%ROWTYPE;
  release_bytes bigint;
  clean_reason text;
BEGIN
  IF p_status NOT IN ('failed', 'cancelled') THEN
    RAISE EXCEPTION 'Upload status must be failed or cancelled.' USING ERRCODE = '22023';
  END IF;

  clean_reason := left(COALESCE(NULLIF(btrim(p_reason), ''), 'Upload failed.'), 500);

  -- Lock the usage row before the session row to keep the same lock order as
  -- media_reserve_upload and media_expire_sessions.
  SELECT * INTO s
  FROM public.media_upload_sessions
  WHERE id = p_session_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  PERFORM 1
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  SELECT * INTO s
  FROM public.media_upload_sessions
  WHERE id = p_session_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  IF s.status = 'completed' THEN
    RETURN jsonb_build_object('status', 'completed', 'session_status', s.status);
  END IF;

  IF s.status NOT IN ('pending', 'uploaded') THEN
    RETURN jsonb_build_object('status', 'noop', 'session_status', s.status);
  END IF;

  release_bytes := s.expected_size_bytes + s.expected_thumbnail_size_bytes;

  UPDATE public.organization_storage_usage
  SET storage_reserved_bytes = GREATEST(0, storage_reserved_bytes - release_bytes),
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.media_upload_sessions
  SET status = p_status,
      failure_reason = clean_reason,
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    s.organization_id, s.user_id, 'user',
    CASE WHEN p_status = 'cancelled' THEN 'upload_cancelled' ELSE 'upload_failed' END,
    s.media_id, s.object_key,
    jsonb_build_object(
      'session_id', s.id,
      'reason', clean_reason,
      'released_bytes', release_bytes
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'session_status', p_status,
    'released_bytes', release_bytes
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Permanently remove a media record after the Edge Function deleted the R2
-- objects. Releases the exact stored size from used bytes.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_delete_record(
  p_media_id uuid,
  p_organization_id text,
  p_actor_id uuid DEFAULT NULL,
  p_actor_role text DEFAULT 'user'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  m public.media_objects%ROWTYPE;
  released bigint;
BEGIN
  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  SELECT * INTO m
  FROM public.media_objects
  WHERE id = p_media_id
    AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  released := m.total_size_bytes;

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = GREATEST(0, storage_used_bytes - released),
      updated_at = now()
  WHERE organization_id = p_organization_id;

  DELETE FROM public.media_objects WHERE id = m.id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    p_organization_id, p_actor_id, p_actor_role, 'media_deleted', m.id, m.object_key,
    jsonb_build_object(
      'released_bytes', released,
      'file_size_bytes', m.file_size_bytes,
      'thumbnail_size_bytes', m.thumbnail_size_bytes,
      'thumbnail_object_key', m.thumbnail_object_key,
      'media_category', m.media_category
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'released_bytes', released,
    'object_key', m.object_key,
    'thumbnail_object_key', m.thumbnail_object_key
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Rebuild used and reserved bytes from the source rows. Reserved bytes cover
-- active, unexpired upload sessions; used bytes cover active media objects.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_reconcile_usage(p_organization_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  before_row public.organization_storage_usage%ROWTYPE;
  computed_used bigint;
  computed_reserved bigint;
BEGIN
  PERFORM public.media_expire_sessions(p_organization_id);

  SELECT * INTO before_row
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  SELECT COALESCE(sum(total_size_bytes), 0) INTO computed_used
  FROM public.media_objects
  WHERE organization_id = p_organization_id;

  SELECT COALESCE(sum(expected_size_bytes + expected_thumbnail_size_bytes), 0) INTO computed_reserved
  FROM public.media_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'uploaded')
    AND expires_at > now();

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
    'reserved_before_bytes', before_row.storage_reserved_bytes,
    'reserved_after_bytes', computed_reserved,
    'reconciled_at', now()
  );
END;
$$;

-- ---------------------------------------------------------------------------
-- Function privileges: quota and storage engine functions run with the
-- service role only (through the media-storage Edge Function).
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION public.media_expire_sessions(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.media_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, text, text,
  bigint, bigint, integer, integer, text, timestamptz, uuid
) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.media_finalize_upload(uuid, bigint, bigint) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.media_fail_upload(uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.media_delete_record(uuid, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.media_reconcile_usage(text) FROM PUBLIC;

REVOKE ALL ON FUNCTION public.media_expire_sessions(text) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.media_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, text, text,
  bigint, bigint, integer, integer, text, timestamptz, uuid
) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.media_finalize_upload(uuid, bigint, bigint) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.media_fail_upload(uuid, text, text) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.media_delete_record(uuid, text, uuid, text) FROM anon, authenticated;
REVOKE ALL ON FUNCTION public.media_reconcile_usage(text) FROM anon, authenticated;

GRANT EXECUTE ON FUNCTION public.media_expire_sessions(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, text, text,
  bigint, bigint, integer, integer, text, timestamptz, uuid
) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_finalize_upload(uuid, bigint, bigint) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_fail_upload(uuid, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_delete_record(uuid, text, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_reconcile_usage(text) TO service_role;

REVOKE ALL ON FUNCTION public.storage_warning_level(bigint, bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.storage_warning_level(bigint, bigint) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Row level security: organization members read their own media metadata.
-- Platform admins read everything. No client role can insert, update or
-- delete storage rows directly; writes go through the Edge Function.
-- ---------------------------------------------------------------------------

ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.storage_providers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_storage_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.media_objects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.media_upload_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.storage_audit_logs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.platform_settings FROM anon, authenticated;
REVOKE ALL ON TABLE public.storage_providers FROM anon, authenticated;
REVOKE ALL ON TABLE public.organization_storage_usage FROM anon, authenticated;
REVOKE ALL ON TABLE public.media_objects FROM anon, authenticated;
REVOKE ALL ON TABLE public.media_upload_sessions FROM anon, authenticated;
REVOKE ALL ON TABLE public.storage_audit_logs FROM anon, authenticated;

GRANT SELECT ON TABLE public.platform_settings TO authenticated;
GRANT SELECT ON TABLE public.storage_providers TO authenticated;
GRANT SELECT ON TABLE public.organization_storage_usage TO authenticated;
GRANT SELECT ON TABLE public.media_objects TO authenticated;
GRANT SELECT ON TABLE public.media_upload_sessions TO authenticated;
GRANT SELECT ON TABLE public.storage_audit_logs TO authenticated;

GRANT ALL ON TABLE public.platform_settings TO service_role;
GRANT ALL ON TABLE public.storage_providers TO service_role;
GRANT ALL ON TABLE public.organization_storage_usage TO service_role;
GRANT ALL ON TABLE public.media_objects TO service_role;
GRANT ALL ON TABLE public.media_upload_sessions TO service_role;
GRANT ALL ON TABLE public.storage_audit_logs TO service_role;

DROP POLICY IF EXISTS "platform_admins_select_platform_settings" ON public.platform_settings;
CREATE POLICY "platform_admins_select_platform_settings"
ON public.platform_settings
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "org_members_select_storage_providers" ON public.storage_providers;
CREATE POLICY "org_members_select_storage_providers"
ON public.storage_providers
FOR SELECT
TO authenticated
USING (organization_id = public.current_org_id());

DROP POLICY IF EXISTS "platform_admins_select_storage_providers" ON public.storage_providers;
CREATE POLICY "platform_admins_select_storage_providers"
ON public.storage_providers
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "org_members_select_storage_usage" ON public.organization_storage_usage;
CREATE POLICY "org_members_select_storage_usage"
ON public.organization_storage_usage
FOR SELECT
TO authenticated
USING (organization_id = public.current_org_id());

DROP POLICY IF EXISTS "platform_admins_select_storage_usage" ON public.organization_storage_usage;
CREATE POLICY "platform_admins_select_storage_usage"
ON public.organization_storage_usage
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "org_members_select_media_objects" ON public.media_objects;
CREATE POLICY "org_members_select_media_objects"
ON public.media_objects
FOR SELECT
TO authenticated
USING (organization_id = public.current_org_id());

DROP POLICY IF EXISTS "platform_admins_select_media_objects" ON public.media_objects;
CREATE POLICY "platform_admins_select_media_objects"
ON public.media_objects
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "org_members_select_media_upload_sessions" ON public.media_upload_sessions;
CREATE POLICY "org_members_select_media_upload_sessions"
ON public.media_upload_sessions
FOR SELECT
TO authenticated
USING (organization_id = public.current_org_id());

DROP POLICY IF EXISTS "platform_admins_select_media_upload_sessions" ON public.media_upload_sessions;
CREATE POLICY "platform_admins_select_media_upload_sessions"
ON public.media_upload_sessions
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admins_select_storage_audit_logs" ON public.storage_audit_logs;
CREATE POLICY "platform_admins_select_storage_audit_logs"
ON public.storage_audit_logs
FOR SELECT
TO authenticated
USING (public.is_platform_admin());
