-- ============================================================================
-- Package D1: public.inventory RLS Policies (Model I-B, Text-ID Compatible)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- MODEL I-B (APPROVED):
--   * Shop members (admin + artist): SELECT within own org.
--   * Shop admins: INSERT and UPDATE (incl. soft-delete) within own org.
--   * Direct hard DELETE: DENIED (no policy + no grant).
--   * Platform 'su' and anon: DENIED.
--
-- PRECONDITIONS:
--   1. Package A (privilege containment) applied.
--   2. Package C (is_shop_member, is_shop_admin) applied.
--   3. Aggregate audit resolved any active 'owner' role rows on public.users.
--   4. Recommended: promote origin/nightly (59eba988) -> rc -> main so artists
--      do not see dead write controls on InventoryHubPage.
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_member(text)') IS NULL
     OR to_regprocedure('public.is_shop_admin(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D1 aborted: Package C helpers missing.';
  END IF;
END;
$$;

REVOKE ALL ON TABLE public.inventory FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.inventory TO authenticated;
GRANT ALL ON TABLE public.inventory TO service_role;

DROP POLICY IF EXISTS "shop_members_select_inventory" ON public.inventory;
CREATE POLICY "shop_members_select_inventory"
  ON public.inventory FOR SELECT TO authenticated
  USING (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_admins_insert_inventory" ON public.inventory;
CREATE POLICY "shop_admins_insert_inventory"
  ON public.inventory FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_admin(org_id));

DROP POLICY IF EXISTS "shop_admins_update_inventory" ON public.inventory;
CREATE POLICY "shop_admins_update_inventory"
  ON public.inventory FOR UPDATE TO authenticated
  USING (public.is_shop_admin(org_id))
  WITH CHECK (public.is_shop_admin(org_id));

ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity, relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='inventory';
-- Expected: relrowsecurity=true.

SELECT policyname, roles, cmd, qual, with_check FROM pg_policies
WHERE schemaname='public' AND tablename='inventory' ORDER BY policyname;
-- Expected: 3 policies (SELECT member, INSERT admin, UPDATE admin USING+WITH CHECK), zero DELETE.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: NEVER run ALTER TABLE public.inventory DISABLE ROW LEVEL SECURITY;
-- (restores CRITICAL cross-tenant exposure). Policy adjustments only in-place.
-- Failure condition: legitimate admin blocked -> verify user role is 'admin'
-- (not 'owner') and org_id is non-empty.
