-- ============================================================================
-- Package D2: public.quotes RLS Policies (Model Q-B, Interim Text-ID Compatible)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- MODEL Q-B (APPROVED):
--   * Shop admins: org-wide SELECT, INSERT, UPDATE (incl. soft-delete).
--   * Artists (shop members): SELECT, INSERT, UPDATE (incl. soft-delete) ONLY
--     for rows where artist_id = (SELECT auth.uid())::text within their org.
--   * Direct hard DELETE: DENIED (no policy + no grant).
--   * Platform 'su' and anon: DENIED.
--
-- CRITICAL PREREQUISITE (verified in B2.21C):
--   * origin/main (3abd3c62) and origin/rc (78499847) STILL emit
--     'default-artist-uuid' and orElse: () => 1!
--   * PROMOTE origin/nightly (59eba988, v1.0.18-nightly.9) -> rc -> main AND
--     verify rollout BEFORE applying D2, or legacy clients will fail Q-B INSERTs!
--   * After Package F converts quotes.artist_id to uuid, recreate these 3
--     policies dropping the ::text cast (matching staging Migration 47 verbatim).
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_member(text)') IS NULL
     OR to_regprocedure('public.is_shop_admin(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D2 aborted: Package C helpers missing.';
  END IF;
END;
$$;

REVOKE ALL ON TABLE public.quotes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.quotes TO authenticated;
GRANT ALL ON TABLE public.quotes TO service_role;

DROP POLICY IF EXISTS "quotes_select_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_select_admin_or_own_artist"
  ON public.quotes FOR SELECT TO authenticated
  USING (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  );

DROP POLICY IF EXISTS "quotes_insert_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_insert_admin_or_own_artist"
  ON public.quotes FOR INSERT TO authenticated
  WITH CHECK (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  );

DROP POLICY IF EXISTS "quotes_update_admin_or_own_artist" ON public.quotes;
CREATE POLICY "quotes_update_admin_or_own_artist"
  ON public.quotes FOR UPDATE TO authenticated
  USING (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  )
  WITH CHECK (
    public.is_shop_admin(org_id)
    OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())::text)
  );

ALTER TABLE public.quotes ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity, relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='quotes';
-- Expected: relrowsecurity=true.

SELECT policyname, roles, cmd, qual, with_check FROM pg_policies
WHERE schemaname='public' AND tablename='quotes' ORDER BY policyname;
-- Expected: 3 policies (SELECT, INSERT, UPDATE), zero DELETE.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: NEVER disable RLS on public.quotes.
-- Failure condition: quote inserts fail with 42501 -> confirm client version is
-- >= v1.0.18-nightly.9 (no 'default-artist-uuid') and artist_id = auth.uid().
