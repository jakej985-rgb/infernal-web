-- ============================================================================
-- Package D4: public.appointments RLS Policies (PROPOSED — Staging Mig 41 Parity)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- DESIGN BASIS (staging Migration 41 + nightly AppointmentServiceSupabaseImpl):
--   * Production public.appointments has NO artist_id column (15 cols total),
--     so per-artist ownership cannot be enforced without a schema change.
--   * No RolePermissions gate exists on /calendar in Flutter.
--   * Shop members (admin + artist): SELECT, INSERT, UPDATE (incl. soft-delete
--     via is_deleted=true) within own org.
--   * Direct hard DELETE: DENIED (no policy + no grant).
--   * Platform 'su' and anon: DENIED.
--   * Service-role continuity preserved for sync-appointment,
--     sync-all-appointments, media-storage, private-documents.
--   * Trigger on_appointment_changes_trigger fires as postgres on INSERT/UPDATE.
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_member(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D4 aborted: Package C helpers missing.';
  END IF;
END;
$$;

REVOKE ALL ON TABLE public.appointments FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.appointments TO authenticated;
GRANT ALL ON TABLE public.appointments TO service_role;

DROP POLICY IF EXISTS "shop_members_select_appointments" ON public.appointments;
CREATE POLICY "shop_members_select_appointments"
  ON public.appointments FOR SELECT TO authenticated
  USING (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_members_insert_appointments" ON public.appointments;
CREATE POLICY "shop_members_insert_appointments"
  ON public.appointments FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_members_update_appointments" ON public.appointments;
CREATE POLICY "shop_members_update_appointments"
  ON public.appointments FOR UPDATE TO authenticated
  USING (public.is_shop_member(org_id))
  WITH CHECK (public.is_shop_member(org_id));

ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity, relforcerowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='appointments';
-- Expected: relrowsecurity=true.

SELECT policyname, roles, cmd, qual, with_check FROM pg_policies
WHERE schemaname='public' AND tablename='appointments' ORDER BY policyname;
-- Expected: 3 policies (SELECT, INSERT, UPDATE), zero DELETE.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: NEVER disable RLS on public.appointments.
-- Note: Adding artist-level ownership later requires an approved schema
-- migration adding artist_id plus backfilling legacy rows.
