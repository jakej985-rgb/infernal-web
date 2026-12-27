-- ============================================================================
-- Package E: Realtime Publication Isolation Review & Optional Adjustments
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- IMPORTANT:
--   * Removing a table from supabase_realtime is NOT a substitute for RLS!
--   * All 7 tables currently have replica_identity = 'd' (DEFAULT = PK only)
--     and are members of supabase_realtime.
--   * Consumer analysis on origin/nightly (59eba988):
--       - inventory:            CONSUMED (.stream(primaryKey:['id'])) -> KEEP (post-D1 RLS)
--       - quotes:               CONSUMED (.stream(primaryKey:['id'])) -> KEEP (post-D2 RLS)
--       - clients:              CONSUMED (.stream(primaryKey:['id'])) -> KEEP (post-D3 RLS)
--       - appointments:         CONSUMED (.stream(primaryKey:['id'])) -> KEEP (post-D4 RLS)
--       - integration_settings: CONSUMED (.stream(primaryKey:['org_id'])) -> KEEP ONLY after Package B/D5 (smtp_password excluded or dropped!)
--       - communications:       CONSUMED (.stream(primaryKey:['id'])) -> KEEP (post-D7 RLS)
--       - documents (legacy):   NOT CONSUMED on origin/nightly (DocumentService retired!) -> CANDIDATE FOR REMOVAL post-nightly rollout
--
-- NOTE ON REPLICA IDENTITY 'd' (DEFAULT):
--   * Adequate for INSERT and full-row UPDATE events consumed by Supabase Flutter
--     .stream() (primary key present on every table).
--   * Soft-deletes use UPDATE (is_deleted=true), so full row is sent; DELETE
--     events are denied for normal roles.
--
-- NOTE ON ANON REDACTED ENVELOPES (verified in B2.20Y):
--   * Even with RLS ON and anon SELECT revoked, Supabase Realtime postgres_changes
--     emits {record:{}, columns:[], errors:["Error 401: Unauthorized"]} envelopes
--     (zero row data/IDs, but signals event timing). Suppressing event timing
--     requires migrating to private RLS-gated Broadcast channels (future work).
-- ============================================================================

-- PROPOSED ONLY — NOT EXECUTED (Optional removal of retired legacy documents
-- table AFTER origin/nightly 59eba988 is deployed to production):
/*
BEGIN;
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'documents'
  ) THEN
    ALTER PUBLICATION supabase_realtime DROP TABLE public.documents;
  END IF;
END;
$$;
COMMIT;
*/

-- Optional interim removal of integration_settings IF Package B/D5 is delayed
-- (NOTE: stops live UI updates in IntegrationsPage until re-added post-B/D5!):
/*
-- PROPOSED ONLY — NOT EXECUTED
ALTER PUBLICATION supabase_realtime DROP TABLE public.integration_settings;
*/

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT tablename FROM pg_publication_tables
WHERE pubname = 'supabase_realtime' AND schemaname = 'public'
ORDER BY tablename;
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- Re-adding public.documents is ONLY safe after Package D6 RLS is enabled:
/*
-- PROPOSED ONLY — NOT EXECUTED
-- ALTER PUBLICATION supabase_realtime ADD TABLE public.documents;
*/
