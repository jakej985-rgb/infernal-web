-- ============================================================================
-- Package F: Identifier & Composite Foreign-Key Alignment Dependencies
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED (SEPARATE MAINTENANCE WINDOW ONLY)
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- WARNING: IRREVERSIBLE DATA / TYPE TRANSFORMATION WITHOUT VERIFIED BACKUP!
-- DO NOT execute merely for aesthetic consistency. Packages C + D1–D7 enforce
-- full tenant RLS on production's EXISTING text identifiers TODAY!
--
-- Execute Package F ONLY after:
--   1. Verified PITR / logical snapshot backup exists.
--   2. Complete dry-run succeeded on a restored production clone.
--   3. Separately authorized aggregate audit reports 0 non-UUID IDs,
--      0 'default-artist-uuid' / 'default-admin-uuid' values,
--      0 orphaned / cross-org client_id or artist_id references, and
--      0 users.id <-> auth.users.id mismatches.
--   4. origin/nightly (59eba988+) is deployed to production (all clients emit
--      valid UUIDs only).
--
-- VERIFIED DEPENDENCY GRAPH ON PRODUCTION (from pg_constraint metadata):
--   organizations.id (text PK) -- kept as text (matches staging!)
--   users.id (text PK)         -- convert to uuid; note existing RPC
--                                 platform_update_shop_user(p_user_id uuid,...)
--                                 ALREADY expects uuid!
--   clients.id (text PK)       -- referenced by 4 incoming FKs:
--       1. appointments.client_id    (text -> uuid, ON DELETE CASCADE)
--       2. communications.client_id  (text -> uuid, ON DELETE CASCADE)
--       3. documents.client_id       (text -> uuid, ON DELETE CASCADE)
--       4. quotes.client_id          (text -> uuid, ON DELETE SET NULL -> RESTRICT)
--   inventory.id (text PK)     -- 0 incoming FKs (text -> uuid)
--   quotes.id (text PK)        -- 0 incoming FKs (text -> uuid)
--   quotes.artist_id (text)    -- 0 FK currently -> composite (org_id, artist_id) -> users(org_id, id)
--   documents.uploaded_by_user_id (text) -- legacy; audit before converting
--
-- HIGH-LEVEL DEPENDENCY ORDER (sketch — MUST be finalized after clone audit):
-- ============================================================================

/*
-- PROPOSED ONLY — NOT EXECUTED
-- NOT AUTHORIZED — DO NOT EXECUTE
BEGIN;
SET LOCAL lock_timeout = '5s';

-- 1. Drop incoming FKs on public.clients(id).
ALTER TABLE public.appointments   DROP CONSTRAINT IF EXISTS appointments_client_id_fkey;
ALTER TABLE public.communications DROP CONSTRAINT IF EXISTS communications_client_id_fkey;
ALTER TABLE public.documents      DROP CONSTRAINT IF EXISTS documents_client_id_fkey;
ALTER TABLE public.quotes         DROP CONSTRAINT IF EXISTS quotes_client_id_fkey;

-- 2. Drop RLS policies referencing quotes.artist_id (Postgres blocks ALTER TYPE otherwise).
DROP POLICY IF EXISTS "quotes_select_admin_or_own_artist" ON public.quotes;
DROP POLICY IF EXISTS "quotes_insert_admin_or_own_artist" ON public.quotes;
DROP POLICY IF EXISTS "quotes_update_admin_or_own_artist" ON public.quotes;

-- 3. Convert PKs and FKs from text -> uuid (after 0-anomaly verification!).
ALTER TABLE public.users          ALTER COLUMN id        TYPE uuid USING id::uuid;
ALTER TABLE public.clients        ALTER COLUMN id        TYPE uuid USING id::uuid;
ALTER TABLE public.appointments   ALTER COLUMN id        TYPE uuid USING id::uuid,
                                  ALTER COLUMN client_id TYPE uuid USING client_id::uuid;
ALTER TABLE public.communications ALTER COLUMN id        TYPE uuid USING id::uuid,
                                  ALTER COLUMN client_id TYPE uuid USING client_id::uuid;
ALTER TABLE public.documents      ALTER COLUMN id        TYPE uuid USING id::uuid,
                                  ALTER COLUMN client_id TYPE uuid USING client_id::uuid;
ALTER TABLE public.inventory      ALTER COLUMN id        TYPE uuid USING id::uuid;
ALTER TABLE public.quotes         ALTER COLUMN id        TYPE uuid USING id::uuid,
                                  ALTER COLUMN client_id TYPE uuid USING NULLIF(client_id, '')::uuid,
                                  ALTER COLUMN artist_id TYPE uuid USING artist_id::uuid;

-- 4. Add composite unique keys (NULL org_id on platform 'su' users remains distinct/allowed).
ALTER TABLE public.clients ADD CONSTRAINT clients_org_id_id_unique UNIQUE (org_id, id);
ALTER TABLE public.users   ADD CONSTRAINT users_org_id_id_unique   UNIQUE (org_id, id);

-- 5. Recreate composite org-aware FKs (NOT VALID first, then VALIDATE outside heavy locks).
ALTER TABLE public.appointments
  ADD CONSTRAINT appointments_org_client_fkey
  FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT NOT VALID;
ALTER TABLE public.communications
  ADD CONSTRAINT communications_org_client_fkey
  FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT NOT VALID;
ALTER TABLE public.documents
  ADD CONSTRAINT documents_org_client_fkey
  FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT NOT VALID;
ALTER TABLE public.quotes
  ADD CONSTRAINT quotes_org_client_fkey
  FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT NOT VALID,
  ADD CONSTRAINT quotes_org_artist_fkey
  FOREIGN KEY (org_id, artist_id) REFERENCES public.users(org_id, id) ON DELETE RESTRICT NOT VALID;

-- 6. Recreate Q-B policies WITHOUT ::text cast (matching staging Migration 47 verbatim).
CREATE POLICY "quotes_select_admin_or_own_artist"
  ON public.quotes FOR SELECT TO authenticated
  USING (public.is_shop_admin(org_id) OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())));
CREATE POLICY "quotes_insert_admin_or_own_artist"
  ON public.quotes FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_admin(org_id) OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())));
CREATE POLICY "quotes_update_admin_or_own_artist"
  ON public.quotes FOR UPDATE TO authenticated
  USING (public.is_shop_admin(org_id) OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())))
  WITH CHECK (public.is_shop_admin(org_id) OR (public.is_shop_member(org_id) AND artist_id = (SELECT auth.uid())));

COMMIT;

-- 7. Validate constraints separately (SHARE UPDATE EXCLUSIVE lock):
-- ALTER TABLE public.appointments   VALIDATE CONSTRAINT appointments_org_client_fkey;
-- ALTER TABLE public.communications VALIDATE CONSTRAINT communications_org_client_fkey;
-- ALTER TABLE public.documents      VALIDATE CONSTRAINT documents_org_client_fkey;
-- ALTER TABLE public.quotes         VALIDATE CONSTRAINT quotes_org_client_fkey;
-- ALTER TABLE public.quotes         VALIDATE CONSTRAINT quotes_org_artist_fkey;
*/

-- ============================================================================
-- ROLLBACK & RECOVERY
-- ============================================================================
-- * Pre-COMMIT failure (cast/FK/lock_timeout error): Postgres rolls back cleanly.
-- * Post-COMMIT failure: IRREVERSIBLE without PITR / logical snapshot restore!
--   NEVER attempt ad-hoc partial uuid -> text rollback on live data.
