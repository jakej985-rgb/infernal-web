-- ============================================================================
-- Package D6B: Disable Public Access on Legacy storage.buckets 'documents'
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED (SEPARATE AUTHORIZATION REQUIRED)
-- Decision:  APPROVED DESIGN (B2.23 #3) — ONLY AFTER nightly -> rc -> main!
-- ============================================================================
-- Precondition: origin/nightly (>= a1ebf164) must be live on production so
-- legacy DocumentService (which uploaded to public bucket 'documents') is retired.
-- Safety guard: aborts if any objects exist inside bucket 'documents'.
-- ============================================================================

BEGIN;

DO $$
DECLARE
  v_obj_count bigint;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'documents') THEN
    RAISE EXCEPTION 'Package D6B aborted: storage.buckets row documents not found.';
  END IF;
  SELECT count(*) INTO v_obj_count FROM storage.objects WHERE bucket_id = 'documents';
  IF v_obj_count > 0 THEN
    RAISE EXCEPTION 'Package D6B aborted: bucket documents is not empty (% object(s)). Audit objects before flipping public=false.', v_obj_count;
  END IF;
END;
$$;

UPDATE storage.buckets
SET public = false
WHERE id = 'documents';

COMMIT;
