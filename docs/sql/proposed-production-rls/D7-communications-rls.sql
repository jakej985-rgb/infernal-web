-- ============================================================================
-- Package D7: public.communications RLS (PROPOSED — Staging Mig 41 Parity)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- DESIGN BASIS (staging Migration 41 + nightly CommunicationService + send-email):
--   * No RolePermissions gate exists on /communications in Flutter; shop members
--     (admin + artist) read, create, and soft-delete communications.
--   * Direct hard DELETE: DENIED (no policy + no grant).
--   * Platform 'su' and anon: DENIED.
--   * Service-role continuity preserved for send-email and Migration 44
--     email_delivery_claims (claim_email_delivery / complete_email_delivery).
--   * Trigger on_communication_created_trigger fires as postgres on INSERT.
--   * NOTE: Product decision open on whether artists should be create-only vs
--     org-wide read/soft-delete (currently PROPOSED as shop-member RW matching
--     staging Migration 41 and current UI).
--   * IMPORTANT EDGE-FUNCTION COUPLING:
--     Production on_communication_created() currently sends NO webhook secret
--     header. Deploy Migration 44 (Vault + INTERNAL_WEBHOOK_SECRET) alongside
--     nightly send-email/sync-appointment/sync-contact Edge Functions!
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_member(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D7 aborted: Package C helpers missing.';
  END IF;
END;
$$;

REVOKE ALL ON TABLE public.communications FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.communications TO authenticated;
GRANT ALL ON TABLE public.communications TO service_role;

DROP POLICY IF EXISTS "shop_members_select_communications" ON public.communications;
CREATE POLICY "shop_members_select_communications"
  ON public.communications FOR SELECT TO authenticated
  USING (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_members_insert_communications" ON public.communications;
CREATE POLICY "shop_members_insert_communications"
  ON public.communications FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_members_update_communications" ON public.communications;
CREATE POLICY "shop_members_update_communications"
  ON public.communications FOR UPDATE TO authenticated
  USING (public.is_shop_member(org_id))
  WITH CHECK (public.is_shop_member(org_id));

ALTER TABLE public.communications ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='communications';
-- Expected: relrowsecurity=true.

SELECT policyname, roles, cmd, qual, with_check FROM pg_policies
WHERE schemaname='public' AND tablename='communications' ORDER BY policyname;
-- Expected: 3 policies (SELECT, INSERT, UPDATE), zero DELETE.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: NEVER disable RLS on public.communications.
-- If product later restricts artist reads/updates, alter policies in-place.
