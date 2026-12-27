-- Migration 51: External portfolio provider secrets, RPCs, and metadata catalog.
--
-- Keeps 100% of portfolio bytes off platform Cloudflare R2:
--   * `public.portfolio_provider_secrets` stores AES-256-GCM encrypted
--     credentials (`gcm:v1:...` using dedicated PORTFOLIO_ENCRYPTION_KEY) for
--     shop-owned external storage (`s3_compatible`, `google_drive`, `onedrive`).
--     RLS enabled; zero PUBLIC/anon/authenticated grants; service_role only.
--   * `public.portfolio_items` stores lightweight metadata for images living
--     strictly in the shop's connected external provider (never mixed into
--     platform R2 `media_objects` or `organization_storage_usage`).
--   * Atomic SECURITY DEFINER RPCs (`set_shop_portfolio_provider` and
--     `disconnect_shop_portfolio_provider`) require an active shop admin and
--     keep `storage_providers` aligned with Migration 48 constraints.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Encrypted per-shop external portfolio credentials (service_role only)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.portfolio_provider_secrets (
  organization_id text PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  provider_type text NOT NULL
    CHECK (provider_type IN ('s3_compatible', 'google_drive', 'onedrive')),
  account_label text,
  folder_id text,
  encrypted_config text NOT NULL
    CHECK (encrypted_config LIKE 'gcm:v1:%' AND char_length(encrypted_config) <= 16384),
  connected_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT portfolio_provider_secrets_account_label_len
    CHECK (account_label IS NULL OR char_length(account_label) <= 256),
  CONSTRAINT portfolio_provider_secrets_folder_id_len
    CHECK (folder_id IS NULL OR char_length(folder_id) <= 512)
);

ALTER TABLE public.portfolio_provider_secrets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.portfolio_provider_secrets FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.portfolio_provider_secrets TO service_role;

-- ---------------------------------------------------------------------------
-- 2. External portfolio metadata catalog (zero platform R2 objects)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.portfolio_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  uploaded_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  provider_type text NOT NULL
    CHECK (provider_type IN ('s3_compatible', 'google_drive', 'onedrive')),
  external_object_id text NOT NULL
    CHECK (btrim(external_object_id) <> '' AND char_length(external_object_id) <= 1024),
  original_filename text NOT NULL
    CHECK (btrim(original_filename) <> '' AND char_length(original_filename) <= 255),
  content_type text NOT NULL
    CHECK (content_type IN ('image/webp', 'image/jpeg', 'image/png')),
  file_size_bytes bigint NOT NULL
    CHECK (file_size_bytes > 0 AND file_size_bytes <= 8388608),
  title text
    CHECK (title IS NULL OR char_length(title) <= 200),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS portfolio_items_org_created_idx
  ON public.portfolio_items (organization_id, created_at DESC);

ALTER TABLE public.portfolio_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.portfolio_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.portfolio_items TO authenticated;
GRANT ALL ON TABLE public.portfolio_items TO service_role;

DROP POLICY IF EXISTS "shop_members_select_portfolio_items" ON public.portfolio_items;
CREATE POLICY "shop_members_select_portfolio_items"
  ON public.portfolio_items
  FOR SELECT
  TO authenticated
  USING (public.is_shop_member(organization_id));

-- ---------------------------------------------------------------------------
-- 3. Atomic admin-verified RPCs for connecting / disconnecting providers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.set_shop_portfolio_provider(
  p_org_id text,
  p_provider_type text,
  p_account_label text,
  p_folder_id text,
  p_encrypted_config text,
  p_actor_id uuid,
  p_configuration jsonb DEFAULT '{}'::jsonb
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

  INSERT INTO public.portfolio_provider_secrets (
    organization_id,
    provider_type,
    account_label,
    folder_id,
    encrypted_config,
    connected_by,
    created_at,
    updated_at
  ) VALUES (
    p_org_id,
    p_provider_type,
    left(NULLIF(btrim(COALESCE(p_account_label, '')), ''), 256),
    left(NULLIF(btrim(COALESCE(p_folder_id, '')), ''), 512),
    p_encrypted_config,
    p_actor_id,
    v_now,
    v_now
  )
  ON CONFLICT (organization_id) DO UPDATE SET
    provider_type = EXCLUDED.provider_type,
    account_label = EXCLUDED.account_label,
    folder_id = EXCLUDED.folder_id,
    encrypted_config = EXCLUDED.encrypted_config,
    connected_by = EXCLUDED.connected_by,
    updated_at = EXCLUDED.updated_at;

  -- Pause any previous active portfolio route so the unique active-route index
  -- permits the new external route while preserving readability of legacy rows.
  UPDATE public.storage_providers
  SET is_active = false,
      allow_new_uploads = false,
      updated_at = v_now
  WHERE organization_id = p_org_id
    AND storage_class = 'portfolio'
    AND is_active = true;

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
    p_provider_type,
    'portfolio',
    'portfolio_external',
    true,
    true,
    v_config,
    v_now,
    v_now
  )
  RETURNING id INTO v_provider_id;

  RETURN jsonb_build_object(
    'status', 'ok',
    'provider_id', v_provider_id,
    'provider_type', p_provider_type
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb)
  TO service_role;

CREATE OR REPLACE FUNCTION public.disconnect_shop_portfolio_provider(
  p_org_id text,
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

  DELETE FROM public.portfolio_provider_secrets
  WHERE organization_id = p_org_id;

  UPDATE public.storage_providers
  SET is_active = false,
      allow_new_uploads = false,
      decommissioned_at = COALESCE(decommissioned_at, v_now),
      updated_at = v_now
  WHERE organization_id = p_org_id
    AND storage_class = 'portfolio'
    AND provider_type IN ('s3_compatible', 'google_drive', 'onedrive')
    AND (is_active = true OR allow_new_uploads = true);

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.disconnect_shop_portfolio_provider(text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.disconnect_shop_portfolio_provider(text, uuid)
  TO service_role;

COMMIT;
