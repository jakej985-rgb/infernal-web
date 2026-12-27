-- ============================================================================
-- Package D3: public.clients RLS Policies (PROPOSED — Staging Mig 41 Parity)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- DESIGN BASIS (staging Migration 41 + nightly ClientServiceSupabaseImpl):
--   * No RolePermissions gate exists on /contacts for artists vs admins.
--   * Shop members (admin + artist): SELECT, INSERT, UPDATE (incl. soft-delete
--     via is_deleted=true) within own org.
--   * Direct hard DELETE: DENIED (no policy + no grant).
--   * Platform 'su' and anon: DENIED.
--   * Service-role continuity preserved for sync-contact, send-email,
--     private-documents, id-scans, media-storage.
--   * Trigger on_client_changes_trigger fires as postgres on INSERT/UPDATE.
--   * NOTE: Product decision open on whether client soft-delete should later
--     be restricted to shop admins only (currently PROPOSED as shop-member RW).
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_member(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D3 aborted: Package C helpers missing.';
  END IF;
END;
$$;

REVOKE ALL ON TABLE public.clients FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.clients TO authenticated;
GRANT ALL ON TABLE public.clients TO service_role;

DROP POLICY IF EXISTS "shop_members_select_clients" ON public.clients;
CREATE POLICY "shop_members_select_clients"
  ON public.clients FOR SELECT TO authenticated
  USING (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_members_insert_clients" ON public.clients;
CREATE POLICY "shop_members_insert_clients"
  ON public.clients FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_members_update_clients" ON public.clients;
CREATE POLICY "shop_members_update_clients"
  ON public.clients FOR UPDATE TO authenticated
  USING (public.is_shop_member(org_id))
  WITH CHECK (public.is_shop_member(org_id));

ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity, relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='clients';
-- Expected: relrowsecurity=true.

SELECT policyname, roles, cmd, qual, with_check FROM pg_policies
WHERE schemaname='public' AND tablename='clients' ORDER BY policyname;
-- Expected: 3 policies (SELECT, INSERT, UPDATE), zero DELETE.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: NEVER disable RLS on public.clients (exposes PII across tenants
-- and to anon!). Adjust policy predicates only if approved by product/security.
-- If client soft-delete must be restricted to admins later, replace UPDATE
-- policy WITH CHECK or split soft-delete via dedicated RPC/admin policy.
