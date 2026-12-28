-- Migration 52: Multi-provider external portfolio connections & storage quota tracking.
--
-- Non-destructive migration that preserves all existing connected provider rows
-- (such as an already-connected Google Drive account) with zero re-auth:
--   * Replaces PRIMARY KEY (organization_id) on `public.portfolio_provider_secrets`
--     with `id uuid PRIMARY KEY`, allowing a shop to connect Google Drive,
--     Microsoft OneDrive, and BYO S3/R2 simultaneously (and even multiple accounts).
--   * Adds `is_default` (at most one default upload target per organization) plus
--     cached provider drive quota columns (`last_quota_total_bytes`,
--     `last_quota_used_bytes`, `last_quota_remaining_bytes`, `last_quota_checked_at`).
--   * Adds `provider_connection_id` FK (`ON DELETE SET NULL`) on `public.portfolio_items`
--     and backfills existing rows.
--   * Updates SECURITY DEFINER `service_role`-only RPCs:
--       - set_shop_portfolio_provider (preserves peer connections; upserts same account)
--       - set_default_portfolio_provider
--       - disconnect_shop_portfolio_provider (optional p_connection_id)

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Evolve portfolio_provider_secrets from 1-per-org to multi-provider
-- ---------------------------------------------------------------------------

ALTER TABLE public.portfolio_provider_secrets
  ADD COLUMN IF NOT EXISTS id uuid DEFAULT gen_random_uuid() NOT NULL,
  ADD COLUMN IF NOT EXISTS is_default boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS last_quota_total_bytes bigint
    CHECK (last_quota_total_bytes IS NULL OR last_quota_total_bytes >= 0),
  ADD COLUMN IF NOT EXISTS last_quota_used_bytes bigint
    CHECK (last_quota_used_bytes IS NULL OR last_quota_used_bytes >= 0),
  ADD COLUMN IF NOT EXISTS last_quota_remaining_bytes bigint
    CHECK (last_quota_remaining_bytes IS NULL OR last_quota_remaining_bytes >= 0),
  ADD COLUMN IF NOT EXISTS last_quota_checked_at timestamptz;

-- Existing single-row connections become their organization's default target.
UPDATE public.portfolio_provider_secrets p
SET is_default = true
WHERE NOT EXISTS (
  SELECT 1
  FROM public.portfolio_provider_secrets other
  WHERE other.organization_id = p.organization_id
    AND other.is_default = true
);

-- Drop primary key on organization_id (only if not already switched to id)
-- and promote id to PRIMARY KEY.
DO $$
DECLARE
  v_pk_cols text;
BEGIN
  SELECT string_agg(a.attname, ',' ORDER BY a.attnum)
  INTO v_pk_cols
  FROM pg_constraint c
  JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
  WHERE c.conrelid = 'public.portfolio_provider_secrets'::regclass
    AND c.contype = 'p';

  IF v_pk_cols = 'organization_id' THEN
    ALTER TABLE public.portfolio_provider_secrets
      DROP CONSTRAINT portfolio_provider_secrets_pkey;
    ALTER TABLE public.portfolio_provider_secrets
      ADD CONSTRAINT portfolio_provider_secrets_pkey PRIMARY KEY (id);
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS portfolio_provider_secrets_org_idx
  ON public.portfolio_provider_secrets (organization_id);

CREATE UNIQUE INDEX IF NOT EXISTS portfolio_provider_secrets_one_default_per_org
  ON public.portfolio_provider_secrets (organization_id)
  WHERE is_default;

CREATE UNIQUE INDEX IF NOT EXISTS portfolio_provider_secrets_org_type_account_uidx
  ON public.portfolio_provider_secrets (
    organization_id,
    provider_type,
    (COALESCE(lower(btrim(account_label)), ''))
  );

-- ---------------------------------------------------------------------------
-- 2. Link portfolio_items to the exact provider connection
-- ---------------------------------------------------------------------------

ALTER TABLE public.portfolio_items
  ADD COLUMN IF NOT EXISTS provider_connection_id uuid
    REFERENCES public.portfolio_provider_secrets(id) ON DELETE SET NULL;

UPDATE public.portfolio_items pi
SET provider_connection_id = ps.id
FROM public.portfolio_provider_secrets ps
WHERE pi.provider_connection_id IS NULL
  AND ps.organization_id = pi.organization_id
  AND ps.provider_type = pi.provider_type;

CREATE INDEX IF NOT EXISTS portfolio_items_connection_idx
  ON public.portfolio_items (organization_id, provider_connection_id);

-- ---------------------------------------------------------------------------
-- 3. Multi-provider atomic admin-verified RPCs (service_role only)
-- ---------------------------------------------------------------------------

-- Helper to keep public.storage_providers aligned with the default external route.
CREATE OR REPLACE FUNCTION public.sync_default_portfolio_storage_provider(
  p_org_id text,
  p_now timestamptz
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_default public.portfolio_provider_secrets%ROWTYPE;
  v_provider_id uuid;
BEGIN
  UPDATE public.storage_providers
  SET is_active = false,
      allow_new_uploads = false,
      updated_at = p_now
  WHERE organization_id = p_org_id
    AND storage_class = 'portfolio'
    AND is_active = true;

  SELECT * INTO v_default
  FROM public.portfolio_provider_secrets
  WHERE organization_id = p_org_id
    AND is_default = true
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.storage_providers (
    organization_id,
    provider_type,
    storage_class,
    bucket_key,
    is_active,
    allow_new_uploads,
    configuration,
    created_at,
    updated_at
  ) VALUES (
    p_org_id,
    v_default.provider_type,
    'portfolio',
    'portfolio_external',
    true,
    true,
    jsonb_build_object(
      'connection_id', v_default.id,
      'account_label', COALESCE(v_default.account_label, v_default.provider_type)
    ),
    p_now,
    p_now
  )
  RETURNING id INTO v_provider_id;

  RETURN v_provider_id;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_default_portfolio_storage_provider(text, timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sync_default_portfolio_storage_provider(text, timestamptz)
  TO service_role;

-- Drop old 7-arg signature before creating the 8-arg version with default arg
-- so there is never an ambiguous overload.
DROP FUNCTION IF EXISTS public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb);

CREATE OR REPLACE FUNCTION public.set_shop_portfolio_provider(
  p_org_id text,
  p_provider_type text,
  p_account_label text,
  p_folder_id text,
  p_encrypted_config text,
  p_actor_id uuid,
  p_configuration jsonb DEFAULT '{}'::jsonb,
  p_set_default boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
  v_config jsonb := COALESCE(p_configuration, '{}'::jsonb);
  v_label text := left(NULLIF(btrim(COALESCE(p_account_label, '')), ''), 256);
  v_folder text := left(NULLIF(btrim(COALESCE(p_folder_id, '')), ''), 512);
  v_existing_id uuid;
  v_connection_id uuid;
  v_has_other_default boolean;
  v_make_default boolean;
  v_provider_id uuid;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  IF p_provider_type IS NULL OR p_provider_type NOT IN ('s3_compatible', 'google_drive', 'onedrive') THEN
    RETURN jsonb_build_object('status', 'invalid_provider');
  END IF;

  IF p_encrypted_config IS NULL OR p_encrypted_config NOT LIKE 'gcm:v1:%' THEN
    RETURN jsonb_build_object('status', 'invalid_encrypted_config');
  END IF;

  IF jsonb_typeof(v_config) <> 'object' OR public.storage_config_has_secret_key(v_config) THEN
    RETURN jsonb_build_object('status', 'invalid_configuration');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT id INTO v_existing_id
  FROM public.portfolio_provider_secrets
  WHERE organization_id = p_org_id
    AND provider_type = p_provider_type
    AND COALESCE(lower(btrim(account_label)), '') = COALESCE(lower(v_label), '')
  LIMIT 1;

  SELECT EXISTS (
    SELECT 1
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
      AND is_default = true
      AND (v_existing_id IS NULL OR id <> v_existing_id)
  ) INTO v_has_other_default;

  v_make_default := COALESCE(p_set_default, true) OR NOT v_has_other_default;

  IF v_make_default THEN
    UPDATE public.portfolio_provider_secrets
    SET is_default = false,
        updated_at = v_now
    WHERE organization_id = p_org_id
      AND is_default = true;
  END IF;

  IF v_existing_id IS NOT NULL THEN
    UPDATE public.portfolio_provider_secrets
    SET account_label = v_label,
        folder_id = COALESCE(v_folder, folder_id),
        encrypted_config = p_encrypted_config,
        connected_by = p_actor_id,
        is_default = v_make_default,
        updated_at = v_now
    WHERE id = v_existing_id
    RETURNING id INTO v_connection_id;
  ELSE
    INSERT INTO public.portfolio_provider_secrets (
      organization_id,
      provider_type,
      account_label,
      folder_id,
      encrypted_config,
      connected_by,
      is_default,
      created_at,
      updated_at
    ) VALUES (
      p_org_id,
      p_provider_type,
      v_label,
      v_folder,
      p_encrypted_config,
      p_actor_id,
      v_make_default,
      v_now,
      v_now
    )
    RETURNING id INTO v_connection_id;
  END IF;

  v_provider_id := public.sync_default_portfolio_storage_provider(p_org_id, v_now);

  RETURN jsonb_build_object(
    'status', 'ok',
    'connection_id', v_connection_id,
    'provider_id', v_provider_id,
    'provider_type', p_provider_type,
    'is_default', v_make_default
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb, boolean)
  TO service_role;

CREATE OR REPLACE FUNCTION public.set_default_portfolio_provider(
  p_org_id text,
  p_connection_id uuid,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
  v_target public.portfolio_provider_secrets%ROWTYPE;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_connection_id IS NULL OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT * INTO v_target
  FROM public.portfolio_provider_secrets
  WHERE id = p_connection_id
    AND organization_id = p_org_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  UPDATE public.portfolio_provider_secrets
  SET is_default = false,
      updated_at = v_now
  WHERE organization_id = p_org_id
    AND is_default = true;

  UPDATE public.portfolio_provider_secrets
  SET is_default = true,
      updated_at = v_now
  WHERE id = p_connection_id;

  PERFORM public.sync_default_portfolio_storage_provider(p_org_id, v_now);

  RETURN jsonb_build_object('status', 'ok', 'connection_id', p_connection_id);
END;
$$;

REVOKE ALL ON FUNCTION public.set_default_portfolio_provider(text, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_default_portfolio_provider(text, uuid, uuid)
  TO service_role;

DROP FUNCTION IF EXISTS public.disconnect_shop_portfolio_provider(text, uuid);

CREATE OR REPLACE FUNCTION public.disconnect_shop_portfolio_provider(
  p_org_id text,
  p_actor_id uuid,
  p_connection_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
  v_promote_id uuid;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  IF p_connection_id IS NULL THEN
    DELETE FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id;
  ELSE
    DELETE FROM public.portfolio_provider_secrets
    WHERE id = p_connection_id
      AND organization_id = p_org_id;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
      AND is_default = true
  ) THEN
    SELECT id INTO v_promote_id
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
    ORDER BY created_at ASC
    LIMIT 1;

    IF v_promote_id IS NOT NULL THEN
      UPDATE public.portfolio_provider_secrets
      SET is_default = true,
          updated_at = v_now
      WHERE id = v_promote_id;
    END IF;
  END IF;

  PERFORM public.sync_default_portfolio_storage_provider(p_org_id, v_now);

  IF NOT EXISTS (
    SELECT 1
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
  ) THEN
    UPDATE public.storage_providers
    SET is_active = false,
        allow_new_uploads = false,
        decommissioned_at = COALESCE(decommissioned_at, v_now),
        updated_at = v_now
    WHERE organization_id = p_org_id
      AND storage_class = 'portfolio'
      AND provider_type IN ('s3_compatible', 'google_drive', 'onedrive')
      AND (is_active = true OR allow_new_uploads = true);
  END IF;

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.disconnect_shop_portfolio_provider(text, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.disconnect_shop_portfolio_provider(text, uuid, uuid)
  TO service_role;

COMMIT;
