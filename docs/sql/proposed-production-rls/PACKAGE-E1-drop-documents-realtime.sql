-- ============================================================================
-- Package E1: Remove Retired public.documents From supabase_realtime
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED (SEPARATE AUTHORIZATION REQUIRED)
-- Decision:  APPROVED DESIGN (B2.23 #4) — ONLY AFTER nightly -> rc -> main!
-- ============================================================================
-- Precondition: origin/nightly (>= a1ebf164) must be live on production so
-- retired DocumentService no longer subscribes to public.documents Realtime.
-- Note: Active private documents live in client_documents (non-Realtime, audited).
-- ============================================================================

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
