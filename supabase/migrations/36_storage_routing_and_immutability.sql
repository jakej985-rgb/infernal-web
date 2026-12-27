-- Stage 2: Multi-class storage routing, immutable provider provenance,
-- shop-privileged authorization helpers (excluding platform 'su'),
-- atomic finalize transitions (fixing V-03), replacement authz (V-04),
-- idempotency fingerprint + uploads_disabled enforcement (V-07),
-- and canonical deadlock-free lock ordering:
--   1. public.organization_storage_usage (FOR UPDATE)
--   2. *_upload_sessions (ORDER BY id FOR UPDATE)
--   3. media_objects / document_objects / client_id_scans (FOR UPDATE)
--   4. Audit INSERT
--
-- Note: Broad RLS remediation for legacy public.clients, public.appointments,
-- and public.communications is intentionally kept separate from storage
-- migrations. Only minimal compatibility additions (is_deleted if absent,
-- UNIQUE(org_id, id) for composite cross-tenant FKs) are applied here.

-- ---------------------------------------------------------------------------
-- 1. Dedicated shop-scoped authorization helpers (D3, D4, D7)
--    Explicitly EXCLUDE platform 'su' even if an su row carries an org_id.
--    Keep legacy current_org_id() / is_org_admin() untouched for migrations
--    13/15/26 backwards compatibility.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.current_shop_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.org_id
  FROM public.users u
  WHERE u.id::text = (SELECT auth.uid())::text
    AND u.is_deleted = false
    AND u.org_id IS NOT NULL
    AND btrim(u.org_id) <> ''
    AND lower(btrim(u.role)) IN ('admin', 'artist')
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.current_shop_admin_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.org_id
  FROM public.users u
  WHERE u.id::text = (SELECT auth.uid())::text
    AND u.is_deleted = false
    AND u.org_id IS NOT NULL
    AND btrim(u.org_id) <> ''
    AND lower(btrim(u.role)) = 'admin'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.is_shop_admin(p_org_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    p_org_id IS NOT NULL
      AND btrim(p_org_id) <> ''
      AND p_org_id = public.current_shop_admin_org_id(),
    false
  );
$$;

CREATE OR REPLACE FUNCTION public.is_shop_privileged(p_org_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT public.is_shop_admin(p_org_id);
$$;

CREATE OR REPLACE FUNCTION public.is_shop_member(p_org_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    p_org_id IS NOT NULL
      AND btrim(p_org_id) <> ''
      AND p_org_id = public.current_shop_org_id(),
    false
  );
$$;

CREATE OR REPLACE FUNCTION public.assert_actor_is_shop_privileged(
  p_actor_id uuid,
  p_org_id text
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_actor_id IS NULL OR p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RAISE EXCEPTION 'Shop admin authorization required.' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.users u
    WHERE u.id = p_actor_id
      AND u.is_deleted = false
      AND u.org_id = p_org_id
      AND lower(btrim(u.role)) = 'admin'
  ) THEN
    RAISE EXCEPTION 'Shop admin authorization required.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_actor_is_shop_member(
  p_actor_id uuid,
  p_org_id text
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_actor_id IS NULL OR p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RAISE EXCEPTION 'Active shop membership required.' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.users u
    WHERE u.id = p_actor_id
      AND u.is_deleted = false
      AND u.org_id = p_org_id
      AND lower(btrim(u.role)) IN ('admin', 'artist')
  ) THEN
    RAISE EXCEPTION 'Active shop membership required.' USING ERRCODE = '42501';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.current_shop_org_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.current_shop_admin_org_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_shop_admin(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_shop_privileged(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_shop_member(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_shop_org_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_shop_admin_org_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_shop_admin(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_shop_privileged(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_shop_member(text) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.assert_actor_is_shop_privileged(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assert_actor_is_shop_member(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_actor_is_shop_privileged(uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.assert_actor_is_shop_member(uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 2. Minimal schema compatibility for cross-tenant client FKs (no broad RLS)
-- ---------------------------------------------------------------------------

ALTER TABLE public.clients
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false;

ALTER TABLE public.appointments
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'clients_org_id_id_unique'
      AND conrelid = 'public.clients'::regclass
  ) THEN
    ALTER TABLE public.clients
      ADD CONSTRAINT clients_org_id_id_unique UNIQUE (org_id, id);
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Harden secret-key guardrail on storage_providers.configuration (V-14)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.storage_config_has_secret_key(p_config jsonb)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  entry_key text;
  entry_value jsonb;
  str_value text;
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
          'aws_access_key_id', 'aws_secret_access_key',
          'api_key', 'apikey', 'private_key', 'auth', 'authorization',
          'bearer', 'sas', 'sig', 'signature', 'client_secret'
        ])
        OR lower(entry_key) LIKE '%secret%'
        OR lower(entry_key) LIKE '%password%'
        OR lower(entry_key) LIKE '%token%'
        OR lower(entry_key) LIKE '%credential%'
        OR lower(entry_key) LIKE '%private_key%'
        OR lower(entry_key) LIKE '%api_key%'
        OR lower(entry_key) LIKE '%apikey%'
        OR lower(entry_key) LIKE '%authorization%'
        OR lower(entry_key) LIKE '%signature%'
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
  ELSIF jsonb_typeof(p_config) = 'string' THEN
    str_value := p_config #>> '{}';
    -- Reject credentialed URLs such as https://user:pass@host
    IF str_value ~* '^[a-z][a-z0-9+.-]*://[^/\s]*@' THEN
      RETURN true;
    END IF;
  END IF;
  RETURN false;
END;
$$;

-- Tighten search_path on trigger helpers created in migration 33.
ALTER FUNCTION public.enforce_max_active_shops() SET search_path = public, pg_temp;

-- ---------------------------------------------------------------------------
-- 4. Multi-class server-controlled routing on storage_providers (D1, D2)
-- ---------------------------------------------------------------------------

ALTER TABLE public.storage_providers
  ADD COLUMN IF NOT EXISTS storage_class text,
  ADD COLUMN IF NOT EXISTS bucket_key text,
  ADD COLUMN IF NOT EXISTS allow_new_uploads boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS decommissioned_at timestamptz;

UPDATE public.storage_providers
SET storage_class = COALESCE(storage_class, 'private_media'),
    bucket_key = COALESCE(bucket_key, 'private_media')
WHERE storage_class IS NULL OR bucket_key IS NULL;

ALTER TABLE public.storage_providers
  ALTER COLUMN storage_class SET NOT NULL,
  ALTER COLUMN storage_class SET DEFAULT 'private_media',
  ALTER COLUMN bucket_key SET NOT NULL,
  ALTER COLUMN bucket_key SET DEFAULT 'private_media';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'storage_providers_storage_class_check'
      AND conrelid = 'public.storage_providers'::regclass
  ) THEN
    ALTER TABLE public.storage_providers
      ADD CONSTRAINT storage_providers_storage_class_check
      CHECK (storage_class IN ('portfolio', 'private_media', 'private_document', 'id_scan'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'storage_providers_class_bucket_check'
      AND conrelid = 'public.storage_providers'::regclass
  ) THEN
    ALTER TABLE public.storage_providers
      ADD CONSTRAINT storage_providers_class_bucket_check
      CHECK (
        (
          storage_class = 'portfolio'
          AND (
            bucket_key IN ('private_media', 'portfolio_external')
            OR bucket_key ~ '^(r2_media_|ext_portfolio_)[a-z0-9_]+$'
          )
        )
        OR (
          storage_class = 'private_media'
          AND provider_type IN ('cloudflare_r2', 's3_compatible')
          AND (
            bucket_key = 'private_media'
            OR bucket_key ~ '^r2_media_[a-z0-9_]+$'
          )
        )
        OR (
          storage_class = 'private_document'
          AND provider_type IN ('cloudflare_r2', 's3_compatible')
          AND (
            bucket_key = 'private_document'
            OR bucket_key ~ '^r2_docs_[a-z0-9_]+$'
          )
        )
        OR (
          storage_class = 'id_scan'
          AND provider_type IN ('cloudflare_r2', 's3_compatible')
          AND (
            bucket_key = 'id_scan'
            OR bucket_key ~ '^r2_id_scans_[a-z0-9_]+$'
          )
        )
      );
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'storage_providers_decommissioned_no_uploads'
      AND conrelid = 'public.storage_providers'::regclass
  ) THEN
    ALTER TABLE public.storage_providers
      ADD CONSTRAINT storage_providers_decommissioned_no_uploads
      CHECK (decommissioned_at IS NULL OR (is_active = false AND allow_new_uploads = false));
  END IF;
END;
$$;

-- Replace the single-active-provider-per-org index with one active upload
-- route per (organization_id, storage_class), allowing draining rows
-- (allow_new_uploads = false) to coexist for existing-object resolution.
DROP INDEX IF EXISTS public.storage_providers_one_active_per_org;
CREATE UNIQUE INDEX IF NOT EXISTS storage_providers_one_active_upload_per_org_class
ON public.storage_providers (organization_id, storage_class)
WHERE is_active AND allow_new_uploads AND decommissioned_at IS NULL;

CREATE INDEX IF NOT EXISTS storage_providers_org_class_idx
ON public.storage_providers (organization_id, storage_class);

-- Prevent changing routing identity of an existing provider row (objects point
-- to it immutably). Create a new row and drain the old one instead.
CREATE OR REPLACE FUNCTION public.guard_storage_provider_identity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
    OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
    OR NEW.provider_type IS DISTINCT FROM OLD.provider_type
    OR NEW.storage_class IS DISTINCT FROM OLD.storage_class
    OR NEW.bucket_key IS DISTINCT FROM OLD.bucket_key
  THEN
    RAISE EXCEPTION 'Storage provider identity fields are immutable. Create a new provider row and drain the old one.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS storage_providers_guard_identity ON public.storage_providers;
CREATE TRIGGER storage_providers_guard_identity
BEFORE UPDATE ON public.storage_providers
FOR EACH ROW
EXECUTE FUNCTION public.guard_storage_provider_identity();

-- Seed missing per-class active routes for all existing organizations.
-- Existing 'private_media' rows stay intact (preserving C1/C2 provider_ids).
INSERT INTO public.storage_providers (
  organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, configuration
)
SELECT o.id,
       COALESCE(ps.default_storage_provider, 'cloudflare_r2'),
       cls.storage_class,
       cls.bucket_key,
       true,
       true,
       '{}'::jsonb
FROM public.organizations o
LEFT JOIN public.platform_settings ps ON ps.id = 1
CROSS JOIN (
  VALUES
    ('portfolio'::text, 'private_media'::text),
    ('private_media'::text, 'private_media'::text),
    ('private_document'::text, 'private_document'::text),
    ('id_scan'::text, 'id_scan'::text)
) AS cls(storage_class, bucket_key)
WHERE NOT EXISTS (
  SELECT 1
  FROM public.storage_providers sp
  WHERE sp.organization_id = o.id
    AND sp.storage_class = cls.storage_class
    AND sp.is_active
    AND sp.allow_new_uploads
    AND sp.decommissioned_at IS NULL
);

-- New organizations receive quota row + 4 active class routes.
CREATE OR REPLACE FUNCTION public.initialize_organization_storage()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  quota bigint;
  default_provider text;
BEGIN
  SELECT initial_storage_quota_bytes, default_storage_provider
  INTO quota, default_provider
  FROM public.platform_settings
  WHERE id = 1;

  quota := COALESCE(quota, 5368709120);
  default_provider := COALESCE(default_provider, 'cloudflare_r2');

  INSERT INTO public.organization_storage_usage (organization_id, storage_quota_bytes)
  VALUES (NEW.id, quota)
  ON CONFLICT (organization_id) DO NOTHING;

  INSERT INTO public.storage_providers (
    organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, configuration
  )
  SELECT NEW.id, default_provider, cls.storage_class, cls.bucket_key, true, true, '{}'::jsonb
  FROM (
    VALUES
      ('portfolio'::text, 'private_media'::text),
      ('private_media'::text, 'private_media'::text),
      ('private_document'::text, 'private_document'::text),
      ('id_scan'::text, 'id_scan'::text)
  ) AS cls(storage_class, bucket_key)
  WHERE NOT EXISTS (
    SELECT 1
    FROM public.storage_providers sp
    WHERE sp.organization_id = NEW.id
      AND sp.storage_class = cls.storage_class
      AND sp.is_active
      AND sp.allow_new_uploads
      AND sp.decommissioned_at IS NULL
  );

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Immutable provider provenance on media_objects & media_upload_sessions
--    (Preserves existing C1/C2 object keys and physical bucket location.)
-- ---------------------------------------------------------------------------

ALTER TABLE public.media_objects
  ADD COLUMN IF NOT EXISTS storage_class text,
  ADD COLUMN IF NOT EXISTS provider_type text,
  ADD COLUMN IF NOT EXISTS bucket_key text;

ALTER TABLE public.media_upload_sessions
  ADD COLUMN IF NOT EXISTS storage_class text,
  ADD COLUMN IF NOT EXISTS provider_type text,
  ADD COLUMN IF NOT EXISTS bucket_key text,
  ADD COLUMN IF NOT EXISTS request_fingerprint text,
  ADD COLUMN IF NOT EXISTS finalizing_token uuid,
  ADD COLUMN IF NOT EXISTS finalizing_started_at timestamptz;

-- Backfill storage_class per D1 (artist_portfolio follows portfolio).
UPDATE public.media_objects m
SET storage_class = COALESCE(
      m.storage_class,
      CASE
        WHEN m.media_category IN ('portfolio', 'artist_portfolio') THEN 'portfolio'
        ELSE 'private_media'
      END
    ),
    provider_type = COALESCE(m.provider_type, sp.provider_type, 'cloudflare_r2'),
    bucket_key = COALESCE(m.bucket_key, sp.bucket_key, 'private_media')
FROM (
  SELECT id, provider_type, bucket_key FROM public.storage_providers
) sp
WHERE m.provider_id = sp.id
  AND (m.storage_class IS NULL OR m.provider_type IS NULL OR m.bucket_key IS NULL);

UPDATE public.media_objects m
SET storage_class = COALESCE(
      m.storage_class,
      CASE
        WHEN m.media_category IN ('portfolio', 'artist_portfolio') THEN 'portfolio'
        ELSE 'private_media'
      END
    ),
    provider_type = COALESCE(m.provider_type, 'cloudflare_r2'),
    bucket_key = COALESCE(m.bucket_key, 'private_media')
WHERE m.storage_class IS NULL OR m.provider_type IS NULL OR m.bucket_key IS NULL;

-- Backfill missing or cross-class provider_id pointers to match storage_class
-- (both 'portfolio' and 'private_media' initially point at bucket_key 'private_media').
UPDATE public.media_objects m
SET provider_id = sp.id,
    provider_type = sp.provider_type,
    bucket_key = sp.bucket_key
FROM public.storage_providers sp
WHERE sp.organization_id = m.organization_id
  AND sp.storage_class = m.storage_class
  AND sp.is_active = true
  AND sp.allow_new_uploads = true
  AND sp.decommissioned_at IS NULL
  AND (
    m.provider_id IS NULL
    OR (m.media_category IN ('portfolio', 'artist_portfolio') AND EXISTS (
      SELECT 1 FROM public.storage_providers old_sp
      WHERE old_sp.id = m.provider_id AND old_sp.storage_class <> 'portfolio'
        AND old_sp.bucket_key = sp.bucket_key
    ))
  );

UPDATE public.media_upload_sessions s
SET storage_class = COALESCE(
      s.storage_class,
      CASE
        WHEN s.media_category IN ('portfolio', 'artist_portfolio') THEN 'portfolio'
        ELSE 'private_media'
      END
    ),
    provider_type = COALESCE(s.provider_type, sp.provider_type, 'cloudflare_r2'),
    bucket_key = COALESCE(s.bucket_key, sp.bucket_key, 'private_media')
FROM (
  SELECT id, provider_type, bucket_key FROM public.storage_providers
) sp
WHERE s.provider_id = sp.id
  AND (s.storage_class IS NULL OR s.provider_type IS NULL OR s.bucket_key IS NULL);

UPDATE public.media_upload_sessions s
SET storage_class = COALESCE(
      s.storage_class,
      CASE
        WHEN s.media_category IN ('portfolio', 'artist_portfolio') THEN 'portfolio'
        ELSE 'private_media'
      END
    ),
    provider_type = COALESCE(s.provider_type, 'cloudflare_r2'),
    bucket_key = COALESCE(s.bucket_key, 'private_media')
WHERE s.storage_class IS NULL OR s.provider_type IS NULL OR s.bucket_key IS NULL;

UPDATE public.media_upload_sessions s
SET provider_id = sp.id,
    provider_type = sp.provider_type,
    bucket_key = sp.bucket_key
FROM public.storage_providers sp
WHERE sp.organization_id = s.organization_id
  AND sp.storage_class = s.storage_class
  AND sp.is_active = true
  AND sp.allow_new_uploads = true
  AND sp.decommissioned_at IS NULL
  AND (
    s.provider_id IS NULL
    OR (s.media_category IN ('portfolio', 'artist_portfolio') AND EXISTS (
      SELECT 1 FROM public.storage_providers old_sp
      WHERE old_sp.id = s.provider_id AND old_sp.storage_class <> 'portfolio'
        AND old_sp.bucket_key = sp.bucket_key
    ))
  );

ALTER TABLE public.media_objects
  ALTER COLUMN provider_id SET NOT NULL,
  ALTER COLUMN storage_class SET NOT NULL,
  ALTER COLUMN provider_type SET NOT NULL,
  ALTER COLUMN bucket_key SET NOT NULL;

ALTER TABLE public.media_upload_sessions
  ALTER COLUMN provider_id SET NOT NULL,
  ALTER COLUMN storage_class SET NOT NULL,
  ALTER COLUMN provider_type SET NOT NULL,
  ALTER COLUMN bucket_key SET NOT NULL;

-- Replace ON DELETE SET NULL with ON DELETE RESTRICT so provider provenance
-- can never be wiped while objects/sessions reference it.
ALTER TABLE public.media_objects
  DROP CONSTRAINT IF EXISTS media_objects_provider_id_fkey,
  ADD CONSTRAINT media_objects_provider_id_fkey
    FOREIGN KEY (provider_id) REFERENCES public.storage_providers(id) ON DELETE RESTRICT;

ALTER TABLE public.media_upload_sessions
  DROP CONSTRAINT IF EXISTS media_upload_sessions_provider_id_fkey,
  ADD CONSTRAINT media_upload_sessions_provider_id_fkey
    FOREIGN KEY (provider_id) REFERENCES public.storage_providers(id) ON DELETE RESTRICT;

-- Category-to-storage-class CHECK constraints (D1).
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'media_objects_category_class_check'
      AND conrelid = 'public.media_objects'::regclass
  ) THEN
    ALTER TABLE public.media_objects
      ADD CONSTRAINT media_objects_category_class_check
      CHECK (
        (media_category IN ('portfolio', 'artist_portfolio') AND storage_class = 'portfolio')
        OR (media_category IN ('client_photo', 'appointment_image') AND storage_class = 'private_media')
      );
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'media_upload_sessions_category_class_check'
      AND conrelid = 'public.media_upload_sessions'::regclass
  ) THEN
    ALTER TABLE public.media_upload_sessions
      ADD CONSTRAINT media_upload_sessions_category_class_check
      CHECK (
        (media_category IN ('portfolio', 'artist_portfolio') AND storage_class = 'portfolio')
        OR (media_category IN ('client_photo', 'appointment_image') AND storage_class = 'private_media')
      );
  END IF;
END;
$$;

-- Add 'finalizing' status for atomic finalize-vs-abort lock (V-03).
ALTER TABLE public.media_upload_sessions
  DROP CONSTRAINT IF EXISTS media_upload_sessions_status_check,
  ADD CONSTRAINT media_upload_sessions_status_check
    CHECK (status IN ('pending', 'uploaded', 'finalizing', 'completed', 'failed', 'expired', 'cancelled'));

DROP INDEX IF EXISTS public.media_upload_sessions_active_replacement_idx;
CREATE UNIQUE INDEX IF NOT EXISTS media_upload_sessions_active_replacement_idx
ON public.media_upload_sessions (replaces_media_id)
WHERE replaces_media_id IS NOT NULL AND status IN ('pending', 'uploaded', 'finalizing');

DROP INDEX IF EXISTS public.media_upload_sessions_status_expires_idx;
CREATE INDEX IF NOT EXISTS media_upload_sessions_status_expires_idx
ON public.media_upload_sessions (status, expires_at);

-- Immutability triggers on media_objects and media_upload_sessions.
CREATE OR REPLACE FUNCTION public.guard_media_object_immutability()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
    OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
    OR NEW.provider_id IS DISTINCT FROM OLD.provider_id
    OR NEW.provider_type IS DISTINCT FROM OLD.provider_type
    OR NEW.storage_class IS DISTINCT FROM OLD.storage_class
    OR NEW.bucket_key IS DISTINCT FROM OLD.bucket_key
    OR NEW.object_key IS DISTINCT FROM OLD.object_key
    OR NEW.thumbnail_object_key IS DISTINCT FROM OLD.thumbnail_object_key
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'Media object routing identity is immutable.' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS media_objects_guard_immutability ON public.media_objects;
CREATE TRIGGER media_objects_guard_immutability
BEFORE UPDATE ON public.media_objects
FOR EACH ROW
EXECUTE FUNCTION public.guard_media_object_immutability();

CREATE OR REPLACE FUNCTION public.guard_media_session_immutability()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Active/completed sessions keep immutable routing & keys. Failed, expired
  -- or cancelled rows may be reused by an idempotency retry (if fingerprint
  -- matches).
  IF OLD.status IN ('pending', 'uploaded', 'finalizing', 'completed') THEN
    IF NEW.id IS DISTINCT FROM OLD.id
      OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
      OR NEW.user_id IS DISTINCT FROM OLD.user_id
      OR NEW.media_id IS DISTINCT FROM OLD.media_id
      OR NEW.provider_id IS DISTINCT FROM OLD.provider_id
      OR NEW.provider_type IS DISTINCT FROM OLD.provider_type
      OR NEW.storage_class IS DISTINCT FROM OLD.storage_class
      OR NEW.bucket_key IS DISTINCT FROM OLD.bucket_key
      OR NEW.object_key IS DISTINCT FROM OLD.object_key
      OR NEW.thumbnail_object_key IS DISTINCT FROM OLD.thumbnail_object_key
      OR NEW.media_category IS DISTINCT FROM OLD.media_category
      OR NEW.entity_id IS DISTINCT FROM OLD.entity_id
    THEN
      RAISE EXCEPTION 'Active or completed upload session identity is immutable.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS media_upload_sessions_guard_immutability ON public.media_upload_sessions;
CREATE TRIGGER media_upload_sessions_guard_immutability
BEFORE UPDATE ON public.media_upload_sessions
FOR EACH ROW
EXECUTE FUNCTION public.guard_media_session_immutability();

-- ---------------------------------------------------------------------------
-- 6. Hardened media_* RPCs (no duplicate overloads; exact canonical lock order)
-- ---------------------------------------------------------------------------

-- Expire stale media sessions (includes stuck 'finalizing' sessions past expiry).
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
    WHERE (
        (status IN ('pending', 'uploaded') AND expires_at <= now())
        OR (
          status = 'finalizing'
          AND expires_at <= now()
          AND COALESCE(finalizing_started_at, expires_at) <= now() - interval '2 minutes'
        )
      )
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
        AND (
          (status IN ('pending', 'uploaded') AND expires_at <= now())
          OR (
            status = 'finalizing'
            AND expires_at <= now()
            AND COALESCE(finalizing_started_at, expires_at) <= now() - interval '2 minutes'
          )
        )
      ORDER BY id
      FOR UPDATE
    LOOP
      UPDATE public.media_upload_sessions
      SET status = 'expired',
          finalizing_token = NULL,
          finalizing_started_at = NULL,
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

-- Replace media_reserve_upload cleanly (drop prior 18-arg overload first so
-- pg_proc never retains duplicate overloads).
DROP FUNCTION IF EXISTS public.media_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, text, text,
  bigint, bigint, integer, integer, text, timestamptz, uuid
);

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
  p_replaces_media_id uuid DEFAULT NULL,
  p_request_fingerprint text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  caller_row public.users%ROWTYPE;
  prov public.storage_providers%ROWTYPE;
  existing public.media_upload_sessions%ROWTYPE;
  old_media public.media_objects%ROWTYPE;
  expected_class text;
  session_id uuid;
  expected_total bigint;
  old_total bigint := 0;
  requested_bytes bigint;
  active_user_sessions integer;
  active_org_sessions integer;
  computed_fingerprint text;
  clean_idem text;
BEGIN
  IF p_organization_id IS NULL OR btrim(p_organization_id) = '' THEN
    RAISE EXCEPTION 'Organization is required.' USING ERRCODE = '22023';
  END IF;
  IF p_media_category NOT IN ('portfolio', 'artist_portfolio', 'client_photo', 'appointment_image') THEN
    RAISE EXCEPTION 'Invalid media category.' USING ERRCODE = '22023';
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

  -- Verify active shop member (su excluded per D4/V-06).
  SELECT * INTO caller_row
  FROM public.users
  WHERE id = p_user_id;

  IF NOT FOUND OR caller_row.is_deleted = true
    OR caller_row.org_id IS DISTINCT FROM p_organization_id
    OR lower(btrim(caller_row.role)) NOT IN ('admin', 'artist')
  THEN
    RETURN jsonb_build_object('status', 'not_allowed');
  END IF;

  expected_class := CASE
    WHEN p_media_category IN ('portfolio', 'artist_portfolio') THEN 'portfolio'
    ELSE 'private_media'
  END;

  PERFORM public.media_expire_sessions(p_organization_id);

  -- Lock order step 1: organization_storage_usage.
  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  -- V-07: Check uploads_disabled BEFORE idempotency return so disabled shops
  -- cannot mint fresh staging PUT URLs by replaying an old idempotency key.
  IF u.uploads_disabled THEN
    RETURN jsonb_build_object(
      'status', 'uploads_disabled',
      'quota_bytes', u.storage_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', u.storage_reserved_bytes
    );
  END IF;

  -- Validate provider belongs to this org, matches storage_class, and accepts
  -- new uploads (never trust a cross-org or draining provider_id).
  SELECT * INTO prov
  FROM public.storage_providers
  WHERE id = p_provider_id
    AND organization_id = p_organization_id
    AND storage_class = expected_class
    AND is_active = true
    AND allow_new_uploads = true
    AND decommissioned_at IS NULL;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'provider_invalid');
  END IF;

  expected_total := p_expected_size_bytes + p_expected_thumbnail_size_bytes;
  clean_idem := NULLIF(btrim(COALESCE(p_idempotency_key, '')), '');
  computed_fingerprint := COALESCE(
    NULLIF(btrim(COALESCE(p_request_fingerprint, '')), ''),
    p_media_category || '|' || COALESCE(p_entity_id, '') || '|' || p_content_type || '|' ||
      p_expected_size_bytes::text || '|' || p_expected_thumbnail_size_bytes::text || '|' ||
      COALESCE(p_replaces_media_id::text, '')
  );

  -- Lock order step 2: upload session (idempotency check).
  IF clean_idem IS NOT NULL THEN
    SELECT * INTO existing
    FROM public.media_upload_sessions s
    WHERE s.organization_id = p_organization_id
      AND s.user_id = p_user_id
      AND s.idempotency_key = clean_idem
    FOR UPDATE;

    IF FOUND THEN
      -- V-07: Reject reusing the same idempotency key with different parameters.
      IF existing.request_fingerprint IS NOT NULL
        AND existing.request_fingerprint IS DISTINCT FROM computed_fingerprint
      THEN
        RETURN jsonb_build_object('status', 'idempotency_conflict');
      END IF;
      IF existing.request_fingerprint IS NULL AND (
        existing.media_category IS DISTINCT FROM p_media_category
        OR existing.entity_id IS DISTINCT FROM p_entity_id
        OR existing.expected_size_bytes IS DISTINCT FROM p_expected_size_bytes
        OR existing.expected_thumbnail_size_bytes IS DISTINCT FROM p_expected_thumbnail_size_bytes
        OR existing.replaces_media_id IS DISTINCT FROM p_replaces_media_id
      ) THEN
        RETURN jsonb_build_object('status', 'idempotency_conflict');
      END IF;

      IF existing.status = 'completed' THEN
        RETURN jsonb_build_object(
          'status', 'completed',
          'session_id', existing.id,
          'media_id', existing.media_id
        );
      END IF;

      IF existing.status = 'finalizing' THEN
        RETURN jsonb_build_object(
          'status', 'finalizing',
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
          'provider_type', existing.provider_type,
          'storage_class', existing.storage_class,
          'bucket_key', existing.bucket_key,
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

      session_id := existing.id;
    END IF;
  END IF;

  -- V-05 mitigation: cap concurrent active reservations per user and per org.
  SELECT count(*) INTO active_user_sessions
  FROM public.media_upload_sessions
  WHERE organization_id = p_organization_id
    AND user_id = p_user_id
    AND status IN ('pending', 'uploaded', 'finalizing')
    AND expires_at > now();

  IF active_user_sessions >= 20 THEN
    RETURN jsonb_build_object('status', 'too_many_pending_uploads');
  END IF;

  SELECT count(*) INTO active_org_sessions
  FROM public.media_upload_sessions
  WHERE organization_id = p_organization_id
    AND status IN ('pending', 'uploaded', 'finalizing')
    AND expires_at > now();

  IF active_org_sessions >= 100 THEN
    RETURN jsonb_build_object('status', 'too_many_pending_uploads');
  END IF;

  -- Lock order step 3: media_objects (replacement validation — V-04).
  IF p_replaces_media_id IS NOT NULL THEN
    SELECT * INTO old_media
    FROM public.media_objects m
    WHERE m.id = p_replaces_media_id
      AND m.organization_id = p_organization_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RETURN jsonb_build_object('status', 'replacement_not_found');
    END IF;

    IF lower(btrim(caller_row.role)) <> 'admin'
      AND old_media.uploaded_by IS DISTINCT FROM p_user_id
    THEN
      RETURN jsonb_build_object('status', 'replacement_not_allowed');
    END IF;

    IF old_media.media_category IS DISTINCT FROM p_media_category
      OR old_media.entity_id IS DISTINCT FROM p_entity_id
    THEN
      RETURN jsonb_build_object('status', 'replacement_mismatch');
    END IF;

    old_total := old_media.total_size_bytes;

    IF EXISTS (
      SELECT 1
      FROM public.media_upload_sessions s
      WHERE s.replaces_media_id = p_replaces_media_id
        AND s.status IN ('pending', 'uploaded', 'finalizing')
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
      organization_id, user_id, provider_id, provider_type, storage_class, bucket_key,
      media_id, replaces_media_id, object_key, thumbnail_object_key, original_filename,
      media_category, entity_id, content_type, thumbnail_content_type,
      expected_size_bytes, expected_thumbnail_size_bytes,
      width, height, idempotency_key, request_fingerprint, expires_at
    ) VALUES (
      p_organization_id, p_user_id, prov.id, prov.provider_type, prov.storage_class, prov.bucket_key,
      p_media_id, p_replaces_media_id, p_object_key, p_thumbnail_object_key, p_original_filename,
      p_media_category, p_entity_id, p_content_type, p_thumbnail_content_type,
      p_expected_size_bytes, p_expected_thumbnail_size_bytes,
      p_width, p_height, clean_idem, computed_fingerprint, p_expires_at
    )
    RETURNING id INTO session_id;
  ELSE
    UPDATE public.media_upload_sessions
    SET provider_id = prov.id,
        provider_type = prov.provider_type,
        storage_class = prov.storage_class,
        bucket_key = prov.bucket_key,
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
        finalizing_token = NULL,
        finalizing_started_at = NULL,
        failure_reason = NULL,
        request_fingerprint = computed_fingerprint,
        expires_at = p_expires_at,
        updated_at = now(),
        finalized_at = NULL
    WHERE id = session_id;
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_reserved_bytes = storage_reserved_bytes + requested_bytes,
      updated_at = now()
  WHERE organization_id = p_organization_id;

  -- Lock order step 4: audit insert.
  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    p_organization_id, p_user_id, lower(btrim(caller_row.role)), 'upload_reserved', p_media_id, p_object_key,
    jsonb_build_object(
      'session_id', session_id,
      'expected_size_bytes', p_expected_size_bytes,
      'expected_thumbnail_size_bytes', p_expected_thumbnail_size_bytes,
      'media_category', p_media_category,
      'storage_class', prov.storage_class,
      'bucket_key', prov.bucket_key,
      'replaces_media_id', p_replaces_media_id
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'session_id', session_id,
    'media_id', p_media_id,
    'provider_id', prov.id,
    'provider_type', prov.provider_type,
    'storage_class', prov.storage_class,
    'bucket_key', prov.bucket_key,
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

-- Atomic finalize claim (V-03): serializes concurrent finalize & abort calls.
CREATE OR REPLACE FUNCTION public.media_begin_finalize(
  p_session_id uuid,
  p_actor_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.media_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  caller_row public.users%ROWTYPE;
  claim_token uuid;
BEGIN
  SELECT * INTO s FROM public.media_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  -- A-08: When called on behalf of a user actor (service_role invocation),
  -- enforce active shop membership and owner-or-admin privilege inside SQL.
  IF p_actor_id IS NOT NULL THEN
    SELECT * INTO caller_row FROM public.users WHERE id = p_actor_id;
    IF NOT FOUND OR caller_row.is_deleted = true
      OR caller_row.org_id IS DISTINCT FROM s.organization_id
      OR lower(btrim(caller_row.role)) NOT IN ('admin', 'artist')
      OR (p_actor_id <> s.user_id AND lower(btrim(caller_row.role)) <> 'admin')
    THEN
      RETURN jsonb_build_object('status', 'not_allowed');
    END IF;
  END IF;

  -- Lock order step 1: usage row.
  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  -- Lock order step 2: session row.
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
      'actual_size_bytes', COALESCE(s.actual_size_bytes, s.expected_size_bytes),
      'actual_thumbnail_size_bytes', COALESCE(s.actual_thumbnail_size_bytes, s.expected_thumbnail_size_bytes)
    );
  END IF;

  IF s.expires_at <= now() AND (
    s.status IN ('pending', 'uploaded')
    OR (
      s.status = 'finalizing'
      AND COALESCE(s.finalizing_started_at, s.expires_at) <= now() - interval '2 minutes'
    )
  ) THEN
    PERFORM public.media_expire_sessions(s.organization_id);
    RETURN jsonb_build_object('status', 'expired');
  END IF;

  IF u.uploads_disabled THEN
    RETURN jsonb_build_object('status', 'uploads_disabled');
  END IF;

  IF s.status = 'finalizing' THEN
    RETURN jsonb_build_object('status', 'finalizing');
  END IF;

  IF s.status NOT IN ('pending', 'uploaded') THEN
    RETURN jsonb_build_object('status', 'invalid_state', 'session_status', s.status);
  END IF;

  claim_token := gen_random_uuid();
  UPDATE public.media_upload_sessions
  SET status = 'finalizing',
      finalizing_token = claim_token,
      finalizing_started_at = now(),
      updated_at = now()
  WHERE id = s.id;

  RETURN jsonb_build_object('status', 'claimed', 'finalizing_token', claim_token);
END;
$$;

-- Release a finalizing lock back to pending on transient storage errors so
-- finalize can be retried safely without losing the reservation.
CREATE OR REPLACE FUNCTION public.media_release_finalize_lock(
  p_session_id uuid,
  p_finalizing_token uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.media_upload_sessions%ROWTYPE;
BEGIN
  IF p_finalizing_token IS NULL THEN
    RETURN jsonb_build_object('status', 'noop', 'reason', 'missing_token');
  END IF;

  SELECT * INTO s FROM public.media_upload_sessions WHERE id = p_session_id;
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

  IF s.status = 'finalizing' AND s.finalizing_token = p_finalizing_token THEN
    UPDATE public.media_upload_sessions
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

-- Replace media_finalize_upload (drop prior 3-arg overload first).
DROP FUNCTION IF EXISTS public.media_finalize_upload(uuid, bigint, bigint);

CREATE OR REPLACE FUNCTION public.media_finalize_upload(
  p_session_id uuid,
  p_actual_size_bytes bigint,
  p_actual_thumbnail_size_bytes bigint DEFAULT 0,
  p_finalizing_token uuid DEFAULT NULL,
  p_actor_id uuid DEFAULT NULL,
  p_actor_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.media_upload_sessions%ROWTYPE;
  u public.organization_storage_usage%ROWTYPE;
  caller_row public.users%ROWTYPE;
  old_media public.media_objects%ROWTYPE;
  old_total bigint := 0;
  actual_thumb bigint := COALESCE(p_actual_thumbnail_size_bytes, 0);
  actual_total bigint;
  new_used bigint;
  new_reserved bigint;
  old_key text;
  old_thumb_key text;
  old_provider_id uuid;
  old_provider_type text;
  old_bucket_key text;
  effective_actor uuid;
  effective_role text;
BEGIN
  IF p_actual_size_bytes IS NULL OR p_actual_size_bytes <= 0 OR actual_thumb < 0 THEN
    RAISE EXCEPTION 'Actual upload sizes are invalid.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO s FROM public.media_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  -- A-08: Enforce active shop member & owner-or-admin when actor is supplied.
  IF p_actor_id IS NOT NULL THEN
    SELECT * INTO caller_row FROM public.users WHERE id = p_actor_id;
    IF NOT FOUND OR caller_row.is_deleted = true
      OR caller_row.org_id IS DISTINCT FROM s.organization_id
      OR lower(btrim(caller_row.role)) NOT IN ('admin', 'artist')
      OR (p_actor_id <> s.user_id AND lower(btrim(caller_row.role)) <> 'admin')
    THEN
      RETURN jsonb_build_object('status', 'not_allowed');
    END IF;
  END IF;

  -- Lock order step 1: organization_storage_usage.
  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  -- Lock order step 2: upload session.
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

  -- M2: Require an active finalizing lock and exact non-NULL token match,
  -- matching document_finalize_upload and id_scan_finalize_upload.
  IF s.status <> 'finalizing' THEN
    RETURN jsonb_build_object('status', 'invalid_state', 'session_status', s.status);
  END IF;

  IF p_finalizing_token IS NULL OR s.finalizing_token IS DISTINCT FROM p_finalizing_token THEN
    RETURN jsonb_build_object('status', 'finalizing_token_mismatch');
  END IF;

  IF u.uploads_disabled THEN
    RETURN jsonb_build_object('status', 'uploads_disabled');
  END IF;

  effective_actor := COALESCE(p_actor_id, s.user_id);
  effective_role := COALESCE(NULLIF(btrim(COALESCE(p_actor_role, '')), ''), 'user');

  -- Lock order step 3: media_objects (replaced object if present).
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
      old_provider_id := old_media.provider_id;
      old_provider_type := old_media.provider_type;
      old_bucket_key := old_media.bucket_key;
    END IF;
  END IF;

  actual_total := p_actual_size_bytes + actual_thumb;
  new_reserved := GREATEST(
    0,
    u.storage_reserved_bytes - (s.expected_size_bytes + s.expected_thumbnail_size_bytes)
  );
  new_used := GREATEST(0, u.storage_used_bytes - old_total) + actual_total;

  IF new_used + new_reserved > u.storage_quota_bytes THEN
    UPDATE public.organization_storage_usage
    SET storage_reserved_bytes = new_reserved,
        updated_at = now()
    WHERE organization_id = s.organization_id;

    UPDATE public.media_upload_sessions
    SET status = 'failed',
        finalizing_token = NULL,
        finalizing_started_at = NULL,
        failure_reason = 'Verified upload size exceeds the remaining storage quota.',
        actual_size_bytes = p_actual_size_bytes,
        actual_thumbnail_size_bytes = actual_thumb,
        updated_at = now()
    WHERE id = s.id;

    INSERT INTO public.storage_audit_logs (
      organization_id, actor_id, actor_role, action, media_id, object_key, details
    ) VALUES (
      s.organization_id, effective_actor, effective_role, 'upload_rejected_quota', s.media_id, s.object_key,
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
      s.organization_id, effective_actor, effective_role, 'media_replaced', old_media.id, old_key,
      jsonb_build_object(
        'replaced_by_media_id', s.media_id,
        'released_bytes', old_total,
        'old_provider_id', old_provider_id,
        'old_bucket_key', old_bucket_key
      )
    );
  END IF;

  INSERT INTO public.media_objects (
    id, organization_id, uploaded_by, provider_id, provider_type, storage_class, bucket_key,
    object_key, original_filename, content_type, file_size_bytes, media_category, entity_id,
    thumbnail_object_key, thumbnail_size_bytes, width, height, created_at, updated_at
  ) VALUES (
    s.media_id, s.organization_id, s.user_id, s.provider_id, s.provider_type, s.storage_class, s.bucket_key,
    s.object_key, s.original_filename, s.content_type, p_actual_size_bytes, s.media_category, s.entity_id,
    CASE WHEN actual_thumb > 0 THEN s.thumbnail_object_key ELSE NULL END,
    actual_thumb, s.width, s.height, now(), now()
  );

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = new_used,
      storage_reserved_bytes = new_reserved,
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.media_upload_sessions
  SET status = 'completed',
      finalizing_token = NULL,
      finalizing_started_at = NULL,
      actual_size_bytes = p_actual_size_bytes,
      actual_thumbnail_size_bytes = actual_thumb,
      failure_reason = NULL,
      finalized_at = now(),
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    s.organization_id, effective_actor, effective_role, 'upload_finalized', s.media_id, s.object_key,
    jsonb_build_object(
      'session_id', s.id,
      'file_size_bytes', p_actual_size_bytes,
      'thumbnail_size_bytes', actual_thumb,
      'total_size_bytes', actual_total,
      'media_category', s.media_category,
      'storage_class', s.storage_class,
      'bucket_key', s.bucket_key,
      'replaces_media_id', s.replaces_media_id
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'media_id', s.media_id,
    'total_size_bytes', actual_total,
    'file_size_bytes', p_actual_size_bytes,
    'thumbnail_size_bytes', actual_thumb,
    'replaced_object_keys', jsonb_build_array(old_key, old_thumb_key),
    'replaced_provider_id', old_provider_id,
    'replaced_provider_type', old_provider_type,
    'replaced_bucket_key', old_bucket_key
  );
END;
$$;

-- Replace media_fail_upload (blocks abort during 'finalizing' or 'completed',
-- fixes actor attribution — V-03 & V-11).
DROP FUNCTION IF EXISTS public.media_fail_upload(uuid, text, text);

CREATE OR REPLACE FUNCTION public.media_fail_upload(
  p_session_id uuid,
  p_reason text DEFAULT 'Upload failed.',
  p_status text DEFAULT 'failed',
  p_finalizing_token uuid DEFAULT NULL,
  p_actor_id uuid DEFAULT NULL,
  p_actor_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.media_upload_sessions%ROWTYPE;
  caller_row public.users%ROWTYPE;
  release_bytes bigint;
  clean_reason text;
  effective_actor uuid;
  effective_role text;
BEGIN
  IF p_status NOT IN ('failed', 'cancelled') THEN
    RAISE EXCEPTION 'Upload status must be failed or cancelled.' USING ERRCODE = '22023';
  END IF;

  clean_reason := left(COALESCE(NULLIF(btrim(p_reason), ''), 'Upload failed.'), 500);

  SELECT * INTO s FROM public.media_upload_sessions WHERE id = p_session_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'session_not_found');
  END IF;

  -- A-08: Enforce active shop member & owner-or-admin when actor is supplied.
  IF p_actor_id IS NOT NULL THEN
    SELECT * INTO caller_row FROM public.users WHERE id = p_actor_id;
    IF NOT FOUND OR caller_row.is_deleted = true
      OR caller_row.org_id IS DISTINCT FROM s.organization_id
      OR lower(btrim(caller_row.role)) NOT IN ('admin', 'artist')
      OR (p_actor_id <> s.user_id AND lower(btrim(caller_row.role)) <> 'admin')
    THEN
      RETURN jsonb_build_object('status', 'not_allowed');
    END IF;
  END IF;

  -- Lock order step 1: organization_storage_usage.
  PERFORM 1
  FROM public.organization_storage_usage
  WHERE organization_id = s.organization_id
  FOR UPDATE;

  -- Lock order step 2: upload session.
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

  -- V-03: External abort cannot cancel an active finalize holding the lock.
  IF s.status = 'finalizing' THEN
    IF p_finalizing_token IS NULL OR s.finalizing_token IS DISTINCT FROM p_finalizing_token THEN
      RETURN jsonb_build_object('status', 'finalizing', 'session_status', s.status);
    END IF;
  ELSIF s.status NOT IN ('pending', 'uploaded') THEN
    RETURN jsonb_build_object('status', 'noop', 'session_status', s.status);
  END IF;

  release_bytes := s.expected_size_bytes + s.expected_thumbnail_size_bytes;
  effective_actor := COALESCE(p_actor_id, s.user_id);
  effective_role := COALESCE(NULLIF(btrim(COALESCE(p_actor_role, '')), ''), 'user');

  UPDATE public.organization_storage_usage
  SET storage_reserved_bytes = GREATEST(0, storage_reserved_bytes - release_bytes),
      updated_at = now()
  WHERE organization_id = s.organization_id;

  UPDATE public.media_upload_sessions
  SET status = p_status,
      finalizing_token = NULL,
      finalizing_started_at = NULL,
      failure_reason = clean_reason,
      updated_at = now()
  WHERE id = s.id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    s.organization_id, effective_actor, effective_role,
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

-- Append-only guard on storage_audit_logs (V-11).
CREATE OR REPLACE FUNCTION public.guard_storage_audit_append_only()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  RAISE EXCEPTION 'Storage audit logs are append-only.' USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS storage_audit_logs_append_only ON public.storage_audit_logs;
CREATE TRIGGER storage_audit_logs_append_only
BEFORE UPDATE OR DELETE ON public.storage_audit_logs
FOR EACH ROW
EXECUTE FUNCTION public.guard_storage_audit_append_only();

-- A-09: Match document_audit_logs and id_scan_audit_logs TRUNCATE protection.
DROP TRIGGER IF EXISTS storage_audit_logs_no_truncate ON public.storage_audit_logs;
CREATE TRIGGER storage_audit_logs_no_truncate
BEFORE TRUNCATE ON public.storage_audit_logs
EXECUTE FUNCTION public.guard_storage_audit_append_only();

-- Function privileges (service_role only).
REVOKE ALL ON FUNCTION public.media_expire_sessions(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.media_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, text, text,
  bigint, bigint, integer, integer, text, timestamptz, uuid, text
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.media_begin_finalize(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.media_release_finalize_lock(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.media_finalize_upload(uuid, bigint, bigint, uuid, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.media_fail_upload(uuid, text, text, uuid, uuid, text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.media_expire_sessions(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_reserve_upload(
  text, uuid, uuid, uuid, text, text, text, text, text, text, text,
  bigint, bigint, integer, integer, text, timestamptz, uuid, text
) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_begin_finalize(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_release_finalize_lock(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_finalize_upload(uuid, bigint, bigint, uuid, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.media_fail_upload(uuid, text, text, uuid, uuid, text) TO service_role;
