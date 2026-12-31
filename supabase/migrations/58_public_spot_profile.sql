-- Migration 58: Public read-only storefront profile RPC for /s/:slug (Sub-Shops Phase 2).
-- Adds optional public branding/contact fields to public.organizations (nullable,
-- length- and URL-constrained) and exposes get_public_spot_profile(p_slug) strictly
-- for status = 'active' non-ADMIN organizations.
--
-- Privacy boundary: NEVER returns internal IDs, emails, users, clients, documents,
-- ID scans, appointments, pricing, tokens, or private R2 object keys.

BEGIN;

ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS public_bio text,
  ADD COLUMN IF NOT EXISTS public_hours text,
  ADD COLUMN IF NOT EXISTS public_contact_url text;

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_public_bio_len_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_public_bio_len_check
  CHECK (public_bio IS NULL OR char_length(public_bio) <= 500);

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_public_hours_len_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_public_hours_len_check
  CHECK (public_hours IS NULL OR char_length(public_hours) <= 200);

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_public_contact_url_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_public_contact_url_check
  CHECK (
    public_contact_url IS NULL
    OR (
      char_length(public_contact_url) <= 300
      AND public_contact_url ~ '^https://[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}(/.*)?$'
    )
  );

CREATE OR REPLACE FUNCTION public.get_public_spot_profile(
  p_slug text
)
RETURNS TABLE (
  slug text,
  display_name text,
  org_type text,
  parent_name text,
  accent_color text,
  public_bio text,
  public_hours text,
  public_contact_url text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_slug text := lower(btrim(COALESCE(p_slug, '')));
BEGIN
  IF v_slug = '' OR v_slug !~ '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$' THEN
    RETURN;
  END IF;

  RETURN QUERY
  SELECT
    o.slug,
    COALESCE(NULLIF(btrim(s.shop_name), ''), o.name) AS display_name,
    o.org_type,
    CASE
      WHEN p.id IS NOT NULL THEN COALESCE(NULLIF(btrim(ps.shop_name), ''), p.name)
      ELSE NULL
    END AS parent_name,
    CASE
      WHEN s.accent_color ~ '^#[0-9A-Fa-f]{6}$' THEN s.accent_color
      ELSE NULL
    END AS accent_color,
    NULLIF(btrim(COALESCE(o.public_bio, '')), '') AS public_bio,
    NULLIF(btrim(COALESCE(o.public_hours, '')), '') AS public_hours,
    NULLIF(btrim(COALESCE(o.public_contact_url, '')), '') AS public_contact_url
  FROM public.organizations o
  LEFT JOIN public.settings s ON s.org_id = o.id
  LEFT JOIN public.organizations p ON p.id = o.parent_org_id
  LEFT JOIN public.settings ps ON ps.org_id = p.id
  WHERE lower(o.slug) = v_slug
    AND o.status = 'active'
    AND upper(btrim(o.id)) <> 'ADMIN'
  LIMIT 1;
END;
$$;

REVOKE ALL ON FUNCTION public.get_public_spot_profile(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_spot_profile(text)
  TO anon, authenticated, service_role;

COMMIT;
