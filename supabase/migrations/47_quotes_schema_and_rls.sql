-- Migration 47: Add composite UNIQUE (org_id, id) on public.users (non-destructive;
-- NULL org_id platform 'su' rows remain distinct/allowed) and create canonical
-- public.quotes table (UUID PK, UUID client_id and artist_id with composite
-- org-aware FKs), Q-B RLS policies (shop admins org-wide RW; artists own quotes
-- only within their org; no direct hard DELETE; platform 'su' excluded),
-- least-privilege grants, indexes, and idempotent Realtime membership.
--
-- Canonical artist identity verified in B2.20Y:
--   auth.uid() = public.users.id (uuid PK) -> public.users.org_id -> quotes.(org_id, artist_id)
--
-- Forward-only, non-destructive, and idempotent.
-- Target: staging/canonical schema baseline (do NOT run unreviewed on prod).

-- 1. Non-destructive unique constraint enabling composite org-aware artist FK.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'users_org_id_id_unique'
      AND conrelid = 'public.users'::regclass
  ) THEN
    ALTER TABLE public.users
      ADD CONSTRAINT users_org_id_id_unique UNIQUE (org_id, id);
  END IF;
END;
$$;

-- 2. Canonical quotes table (26 columns matching QuoteService with UUID IDs).
CREATE TABLE IF NOT EXISTS public.quotes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text NOT NULL,
  client_id uuid,
  artist_id uuid NOT NULL,
  placement text NOT NULL DEFAULT '',
  style text NOT NULL DEFAULT '',
  is_cover_up boolean NOT NULL DEFAULT false,
  width double precision NOT NULL DEFAULT 0.0,
  height double precision NOT NULL DEFAULT 0.0,
  coverage_level integer NOT NULL DEFAULT 3,
  line_complexity integer NOT NULL DEFAULT 3,
  shading_complexity integer NOT NULL DEFAULT 3,
  color_complexity integer NOT NULL DEFAULT 3,
  difficulty integer NOT NULL DEFAULT 3,
  estimated_hours_low double precision NOT NULL DEFAULT 0.0,
  estimated_hours_high double precision NOT NULL DEFAULT 0.0,
  price_low double precision NOT NULL DEFAULT 0.0,
  price_high double precision NOT NULL DEFAULT 0.0,
  shop_minimum double precision NOT NULL DEFAULT 0.0,
  recommended_deposit double precision NOT NULL DEFAULT 0.0,
  confidence_score double precision NOT NULL DEFAULT 0.0,
  similar_jobs_count integer NOT NULL DEFAULT 0,
  notes text,
  photo_path text,
  is_deleted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  CONSTRAINT quotes_org_id_nonempty_check CHECK (btrim(org_id) <> ''),
  CONSTRAINT quotes_dimensions_nonnegative_check CHECK (width >= 0 AND height >= 0),
  CONSTRAINT quotes_complexity_bounds_check CHECK (
    coverage_level BETWEEN 1 AND 5
    AND line_complexity BETWEEN 1 AND 5
    AND shading_complexity BETWEEN 1 AND 5
    AND color_complexity BETWEEN 1 AND 5
    AND difficulty BETWEEN 1 AND 5
  ),
  CONSTRAINT quotes_hours_bounds_check CHECK (
    estimated_hours_low >= 0
    AND estimated_hours_high >= 0
    AND estimated_hours_high >= estimated_hours_low
  ),
  CONSTRAINT quotes_price_bounds_check CHECK (
    price_low >= 0
    AND price_high >= 0
    AND price_high >= price_low
    AND shop_minimum >= 0
    AND recommended_deposit >= 0
  ),
  CONSTRAINT quotes_confidence_bounds_check CHECK (
    confidence_score >= 0 AND confidence_score <= 1
  ),
  CONSTRAINT quotes_similar_jobs_nonnegative_check CHECK (similar_jobs_count >= 0),
  CONSTRAINT quotes_org_id_fkey
    FOREIGN KEY (org_id) REFERENCES public.organizations(id) ON DELETE CASCADE,
  CONSTRAINT quotes_org_client_fkey
    FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT,
  CONSTRAINT quotes_org_artist_fkey
    FOREIGN KEY (org_id, artist_id) REFERENCES public.users(org_id, id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS quotes_org_active_created_idx
  ON public.quotes (org_id, created_at DESC)
  WHERE is_deleted = false;

CREATE INDEX IF NOT EXISTS quotes_org_artist_active_idx
  ON public.quotes (org_id, artist_id)
  WHERE is_deleted = false;

CREATE INDEX IF NOT EXISTS quotes_org_client_idx
  ON public.quotes (org_id, client_id)
  WHERE client_id IS NOT NULL;

-- Least-privilege grants (soft-delete via UPDATE; no hard DELETE/TRUNCATE/etc.)
REVOKE ALL ON TABLE public.quotes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.quotes TO authenticated;
GRANT ALL ON TABLE public.quotes TO service_role;

ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;

-- Q-B: Shop admins access all quotes in their org; artists access/create/update/
-- soft-delete only their own quotes within their org; platform 'su' excluded.
-- Composite FKs guarantee client_id and artist_id belong to the same org_id.
DROP POLICY IF EXISTS "quotes_select_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_select_admin_or_own_artist"
  ON public.quotes FOR SELECT TO authenticated
  USING (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid()))
  );

DROP POLICY IF EXISTS "quotes_insert_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_insert_admin_or_own_artist"
  ON public.quotes FOR INSERT TO authenticated
  WITH CHECK (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid()))
  );

DROP POLICY IF EXISTS "quotes_update_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_update_admin_or_own_artist"
  ON public.quotes FOR UPDATE TO authenticated
  USING (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid()))
  )
  WITH CHECK (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid()))
  );

-- Idempotent Realtime publication membership.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'quotes'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.quotes;
    END IF;
  END IF;
END;
$$;
