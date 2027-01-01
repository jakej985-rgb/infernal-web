-- Migration 64: Public /s/:slug tattoo inquiry intake table & toggle.
-- Forward-only, idempotent, non-destructive.
-- Public submissions are accepted ONLY via the rate-limited Edge Function
-- `submit-spot-inquiry` using the service role; anon has zero table access.

BEGIN;

-- 1. Optional per-spot toggle to pause incoming public inquiries.
ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS public_inquiries_enabled boolean NOT NULL DEFAULT true;

-- 2. Extend public storefront profile RPC with trailing `public_inquiries_enabled`.
DROP FUNCTION IF EXISTS public.get_public_spot_profile(text);
CREATE FUNCTION public.get_public_spot_profile(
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
  public_contact_url text,
  public_inquiries_enabled boolean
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
    NULLIF(btrim(COALESCE(o.public_contact_url, '')), '') AS public_contact_url,
    COALESCE(o.public_inquiries_enabled, true) AS public_inquiries_enabled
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

-- 3. Incoming inquiries table (service-role insert only; tenant-scoped read/update).
CREATE TABLE IF NOT EXISTS public.spot_inquiries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  client_name text NOT NULL,
  client_email text NOT NULL,
  client_phone text,
  placement text NOT NULL,
  size_estimate text,
  style text,
  budget_range text,
  preferred_dates text,
  description text NOT NULL,
  status text NOT NULL DEFAULT 'new',
  ip_hash text,
  converted_quote_id uuid,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  CONSTRAINT spot_inquiries_org_nonempty_check CHECK (btrim(org_id) <> ''),
  CONSTRAINT spot_inquiries_name_len_check CHECK (char_length(btrim(client_name)) BETWEEN 1 AND 120),
  CONSTRAINT spot_inquiries_email_len_check CHECK (
    char_length(btrim(client_email)) BETWEEN 3 AND 200
    AND btrim(client_email) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
  ),
  CONSTRAINT spot_inquiries_phone_len_check CHECK (client_phone IS NULL OR char_length(client_phone) <= 40),
  CONSTRAINT spot_inquiries_placement_len_check CHECK (char_length(btrim(placement)) BETWEEN 1 AND 120),
  CONSTRAINT spot_inquiries_size_len_check CHECK (size_estimate IS NULL OR char_length(size_estimate) <= 80),
  CONSTRAINT spot_inquiries_style_len_check CHECK (style IS NULL OR char_length(style) <= 80),
  CONSTRAINT spot_inquiries_budget_len_check CHECK (budget_range IS NULL OR char_length(budget_range) <= 80),
  CONSTRAINT spot_inquiries_dates_len_check CHECK (preferred_dates IS NULL OR char_length(preferred_dates) <= 160),
  CONSTRAINT spot_inquiries_desc_len_check CHECK (char_length(btrim(description)) BETWEEN 1 AND 1500),
  CONSTRAINT spot_inquiries_status_check CHECK (status IN ('new', 'reviewed', 'converted', 'archived')),
  CONSTRAINT spot_inquiries_converted_quote_fkey
    FOREIGN KEY (converted_quote_id) REFERENCES public.quotes(id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS spot_inquiries_org_status_created_idx
  ON public.spot_inquiries (org_id, status, created_at DESC);

CREATE INDEX IF NOT EXISTS spot_inquiries_org_ip_created_idx
  ON public.spot_inquiries (org_id, ip_hash, created_at DESC)
  WHERE ip_hash IS NOT NULL;

-- Least-privilege grants: zero anon access; shop members manage status updates.
REVOKE ALL ON TABLE public.spot_inquiries FROM PUBLIC, anon, authenticated;
GRANT SELECT, UPDATE ON TABLE public.spot_inquiries TO authenticated;
GRANT ALL ON TABLE public.spot_inquiries TO service_role;

ALTER TABLE public.spot_inquiries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "spot_inquiries_select_member" ON public.spot_inquiries;
CREATE POLICY "spot_inquiries_select_member"
  ON public.spot_inquiries FOR SELECT TO authenticated
  USING (public.is_shop_admin(org_id) OR public.is_shop_member(org_id));

DROP POLICY IF EXISTS "spot_inquiries_update_member" ON public.spot_inquiries;
CREATE POLICY "spot_inquiries_update_member"
  ON public.spot_inquiries FOR UPDATE TO authenticated
  USING (public.is_shop_admin(org_id) OR public.is_shop_member(org_id))
  WITH CHECK (public.is_shop_admin(org_id) OR public.is_shop_member(org_id));

COMMIT;
