-- Migration 60: Sub-shops & independent contractors — Phase 3 management RPCs.
--   * Self-service public storefront profile RPCs for active shop/sub_shop/contractor admins:
--       - get_my_spot_profile()
--       - update_my_spot_profile(p_slug, p_public_bio, p_public_hours, p_public_contact_url)
--     (Shop admins never receive direct UPDATE on public.organizations.)
--   * Platform admin (role = 'su', not deleted) spot management RPCs:
--       - platform_get_global_org_cap()
--       - platform_update_global_org_cap(p_max_total_active_orgs)
--       - platform_update_spot_caps(p_parent_org_id, p_max_sub_shops, p_max_contractors)
--       - platform_create_child_spot(p_parent_org_id, p_spot_id, p_name, p_org_type, p_slug)
--     (Detaching a child spot reuses existing manage-shop-lifecycle action='detach'.)

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Self-service public spot profile (active shop/spot admins only)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_my_spot_profile()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RETURN NULL;
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR v_user.org_id IS NULL
     OR btrim(v_user.org_id) = ''
     OR upper(btrim(v_user.org_id)) = 'ADMIN'
     OR lower(btrim(COALESCE(v_user.role, ''))) NOT IN ('admin', 'owner')
  THEN
    RETURN NULL;
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = v_user.org_id;

  IF NOT FOUND OR v_org.status <> 'active' THEN
    RETURN NULL;
  END IF;

  RETURN jsonb_build_object(
    'org_id', v_org.id,
    'org_type', v_org.org_type,
    'slug', v_org.slug,
    'public_bio', v_org.public_bio,
    'public_hours', v_org.public_hours,
    'public_contact_url', v_org.public_contact_url
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_spot_profile() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_spot_profile() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.update_my_spot_profile(
  p_slug text,
  p_public_bio text,
  p_public_hours text,
  p_public_contact_url text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
  v_slug text := NULLIF(lower(btrim(COALESCE(p_slug, ''))), '');
  v_bio text := NULLIF(btrim(COALESCE(p_public_bio, '')), '');
  v_hours text := NULLIF(btrim(COALESCE(p_public_hours, '')), '');
  v_url text := NULLIF(btrim(COALESCE(p_public_contact_url, '')), '');
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR v_user.org_id IS NULL
     OR btrim(v_user.org_id) = ''
     OR upper(btrim(v_user.org_id)) = 'ADMIN'
     OR lower(btrim(COALESCE(v_user.role, ''))) NOT IN ('admin', 'owner')
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = v_user.org_id
  FOR UPDATE;

  IF NOT FOUND OR v_org.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  IF v_slug IS NOT NULL AND v_slug !~ '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$' THEN
    RETURN jsonb_build_object('status', 'invalid_slug');
  END IF;
  IF v_bio IS NOT NULL AND char_length(v_bio) > 500 THEN
    RETURN jsonb_build_object('status', 'bio_too_long');
  END IF;
  IF v_hours IS NOT NULL AND char_length(v_hours) > 200 THEN
    RETURN jsonb_build_object('status', 'hours_too_long');
  END IF;
  IF v_url IS NOT NULL AND (
    char_length(v_url) > 300
    OR v_url !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}(/.*)?$'
  ) THEN
    RETURN jsonb_build_object('status', 'invalid_contact_url');
  END IF;

  BEGIN
    UPDATE public.organizations
    SET slug = v_slug,
        public_bio = v_bio,
        public_hours = v_hours,
        public_contact_url = v_url,
        updated_at = now()
    WHERE id = v_org.id;
  EXCEPTION
    WHEN unique_violation THEN
      RETURN jsonb_build_object('status', 'slug_taken');
  END;

  RETURN jsonb_build_object(
    'status', 'ok',
    'org_id', v_org.id,
    'org_type', v_org.org_type,
    'slug', v_slug,
    'public_bio', v_bio,
    'public_hours', v_hours,
    'public_contact_url', v_url
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_my_spot_profile(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_spot_profile(text, text, text, text) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Platform admin (role = 'su') spot caps & child spot creation RPCs
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.platform_get_global_org_cap()
RETURNS integer
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_cap integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR lower(btrim(COALESCE(v_user.role, ''))) <> 'su'
  THEN
    RAISE EXCEPTION 'Forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT max_total_active_orgs INTO v_cap
  FROM public.platform_settings
  WHERE id = 1;

  RETURN v_cap;
END;
$$;

REVOKE ALL ON FUNCTION public.platform_get_global_org_cap() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_get_global_org_cap() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.platform_update_global_org_cap(
  p_max_total_active_orgs integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR lower(btrim(COALESCE(v_user.role, ''))) <> 'su'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  IF p_max_total_active_orgs IS NOT NULL AND p_max_total_active_orgs < 0 THEN
    RETURN jsonb_build_object('status', 'invalid_cap');
  END IF;

  UPDATE public.platform_settings
  SET max_total_active_orgs = p_max_total_active_orgs,
      updated_at = now()
  WHERE id = 1;

  RETURN jsonb_build_object(
    'status', 'ok',
    'max_total_active_orgs', p_max_total_active_orgs
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_update_global_org_cap(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_update_global_org_cap(integer) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.platform_update_spot_caps(
  p_parent_org_id text,
  p_max_sub_shops integer,
  p_max_contractors integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR lower(btrim(COALESCE(v_user.role, ''))) <> 'su'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  IF p_parent_org_id IS NULL OR btrim(p_parent_org_id) = '' OR upper(btrim(p_parent_org_id)) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'invalid_parent');
  END IF;
  IF p_max_sub_shops IS NULL OR p_max_sub_shops < 0 OR p_max_contractors IS NULL OR p_max_contractors < 0 THEN
    RETURN jsonb_build_object('status', 'invalid_cap');
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = btrim(p_parent_org_id)
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;
  IF v_org.org_type <> 'shop' OR v_org.parent_org_id IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'not_standalone_shop');
  END IF;

  UPDATE public.organizations
  SET max_sub_shops = p_max_sub_shops,
      max_contractors = p_max_contractors,
      updated_at = now()
  WHERE id = v_org.id;

  RETURN jsonb_build_object(
    'status', 'ok',
    'org_id', v_org.id,
    'max_sub_shops', p_max_sub_shops,
    'max_contractors', p_max_contractors
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_update_spot_caps(text, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_update_spot_caps(text, integer, integer) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.platform_create_child_spot(
  p_parent_org_id text,
  p_spot_id text,
  p_name text,
  p_org_type text,
  p_slug text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_parent public.organizations%ROWTYPE;
  v_parent_id text := btrim(COALESCE(p_parent_org_id, ''));
  v_spot_id text := lower(btrim(COALESCE(p_spot_id, '')));
  v_name text := btrim(COALESCE(p_name, ''));
  v_type text := lower(btrim(COALESCE(p_org_type, '')));
  v_slug text := NULLIF(lower(btrim(COALESCE(p_slug, ''))), '');
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR lower(btrim(COALESCE(v_user.role, ''))) <> 'su'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  IF v_parent_id = '' OR upper(v_parent_id) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'invalid_parent');
  END IF;
  IF v_spot_id !~ '^[a-z0-9][a-z0-9_-]{1,62}$' OR upper(v_spot_id) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'invalid_spot_id');
  END IF;
  IF v_name = '' OR char_length(v_name) > 100 THEN
    RETURN jsonb_build_object('status', 'invalid_name');
  END IF;
  IF v_type NOT IN ('sub_shop', 'contractor') THEN
    RETURN jsonb_build_object('status', 'invalid_org_type');
  END IF;
  IF v_slug IS NOT NULL AND v_slug !~ '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$' THEN
    RETURN jsonb_build_object('status', 'invalid_slug');
  END IF;

  SELECT * INTO v_parent
  FROM public.organizations
  WHERE id = v_parent_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'parent_not_found');
  END IF;
  IF v_parent.org_type <> 'shop' OR v_parent.parent_org_id IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'invalid_parent');
  END IF;
  IF v_parent.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'parent_inactive');
  END IF;

  BEGIN
    INSERT INTO public.organizations (
      id,
      name,
      parent_org_id,
      org_type,
      slug,
      status,
      max_sub_shops,
      max_contractors
    ) VALUES (
      v_spot_id,
      v_name,
      v_parent.id,
      v_type,
      v_slug,
      'active',
      0,
      0
    );

    INSERT INTO public.settings (org_id, shop_name)
    VALUES (v_spot_id, v_name)
    ON CONFLICT (org_id) DO NOTHING;
  EXCEPTION
    WHEN unique_violation THEN
      RETURN jsonb_build_object('status', 'id_or_slug_taken');
    WHEN SQLSTATE 'P0001' THEN
      RETURN jsonb_build_object('status', 'quota_reached', 'message', SQLERRM);
  END;

  RETURN jsonb_build_object(
    'status', 'ok',
    'org_id', v_spot_id,
    'parent_org_id', v_parent.id,
    'org_type', v_type,
    'name', v_name,
    'slug', v_slug
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_create_child_spot(text, text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_create_child_spot(text, text, text, text, text) TO authenticated, service_role;

COMMIT;
