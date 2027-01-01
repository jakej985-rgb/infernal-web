-- Migration 66: Expose and update organizations.public_inquiries_enabled
-- via self-service storefront RPCs (get_my_spot_profile / update_my_spot_profile).
-- Forward-only, idempotent, non-destructive.

BEGIN;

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
    'public_contact_url', v_org.public_contact_url,
    'public_inquiries_enabled', COALESCE(v_org.public_inquiries_enabled, true)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_spot_profile() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_spot_profile() TO authenticated, service_role;

-- Replace the 4-arg signature with a backward-compatible 5-arg signature
-- (p_public_inquiries_enabled defaults to NULL to preserve existing value).
DROP FUNCTION IF EXISTS public.update_my_spot_profile(text, text, text, text);
CREATE OR REPLACE FUNCTION public.update_my_spot_profile(
  p_slug text,
  p_public_bio text,
  p_public_hours text,
  p_public_contact_url text,
  p_public_inquiries_enabled boolean DEFAULT NULL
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
  v_inquiries_enabled boolean;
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
        public_inquiries_enabled = COALESCE(
          p_public_inquiries_enabled,
          public_inquiries_enabled,
          true
        ),
        updated_at = now()
    WHERE id = v_org.id
    RETURNING public_inquiries_enabled INTO v_inquiries_enabled;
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
    'public_contact_url', v_url,
    'public_inquiries_enabled', v_inquiries_enabled
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_my_spot_profile(text, text, text, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_my_spot_profile(text, text, text, text, boolean)
  TO authenticated, service_role;

COMMIT;
