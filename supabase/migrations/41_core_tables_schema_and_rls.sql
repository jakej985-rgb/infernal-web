-- Migration 41: Complete core shop tables (clients, appointments, communications),
-- enforce tenant-consistent FKs and least-privilege shop-member RLS (su excluded),
-- tighten SECURITY DEFINER trigger function privileges, harden pre-36 function
-- search_path settings to include pg_temp, and add SQL-layer actor validation
-- to media_delete_record.
--
-- Forward-only, non-destructive, and idempotent.

-- ---------------------------------------------------------------------------
-- 1. Complete missing application columns (non-destructive; minimal inserts
--    such as INSERT INTO public.clients (org_id) continue to work via defaults)
-- ---------------------------------------------------------------------------

ALTER TABLE public.clients
  ADD COLUMN IF NOT EXISTS first_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS middle_name text DEFAULT '',
  ADD COLUMN IF NOT EXISTS last_name text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS email text DEFAULT '',
  ADD COLUMN IF NOT EXISTS phone text DEFAULT '',
  ADD COLUMN IF NOT EXISTS notes text DEFAULT '',
  ADD COLUMN IF NOT EXISTS photo_path text DEFAULT '',
  ADD COLUMN IF NOT EXISTS google_contact_resource_name text,
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false;

ALTER TABLE public.appointments
  ADD COLUMN IF NOT EXISTS client_id uuid,
  ADD COLUMN IF NOT EXISTS client_name text DEFAULT '',
  ADD COLUMN IF NOT EXISTS title text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS notes text DEFAULT '',
  ADD COLUMN IF NOT EXISTS start_time timestamptz,
  ADD COLUMN IF NOT EXISTS end_time timestamptz,
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'Scheduled',
  ADD COLUMN IF NOT EXISTS price_charged numeric NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS final_price numeric,
  ADD COLUMN IF NOT EXISTS google_event_id text,
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false;

ALTER TABLE public.communications
  ADD COLUMN IF NOT EXISTS client_id uuid,
  ADD COLUMN IF NOT EXISTS client_name text DEFAULT '',
  ADD COLUMN IF NOT EXISTS type text,
  ADD COLUMN IF NOT EXISTS direction text,
  ADD COLUMN IF NOT EXISTS content text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS sent_at timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS status text DEFAULT 'SENT',
  ADD COLUMN IF NOT EXISTS last_modified_by text DEFAULT 'App',
  ADD COLUMN IF NOT EXISTS is_deleted boolean NOT NULL DEFAULT false;

-- ---------------------------------------------------------------------------
-- 2. Non-destructive data pre-validation before NOT NULL / FK constraints
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  bad_count bigint;
BEGIN
  SELECT count(*) INTO bad_count
  FROM public.clients
  WHERE org_id IS NULL OR btrim(org_id) = '';
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.clients row(s) have NULL or empty org_id.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.appointments
  WHERE org_id IS NULL OR btrim(org_id) = '';
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.appointments row(s) have NULL or empty org_id.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.communications
  WHERE org_id IS NULL OR btrim(org_id) = '';
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.communications row(s) have NULL or empty org_id.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.clients c
  WHERE NOT EXISTS (SELECT 1 FROM public.organizations o WHERE o.id = c.org_id);
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.clients row(s) reference missing organizations.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.appointments a
  WHERE NOT EXISTS (SELECT 1 FROM public.organizations o WHERE o.id = a.org_id);
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.appointments row(s) reference missing organizations.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.communications m
  WHERE NOT EXISTS (SELECT 1 FROM public.organizations o WHERE o.id = m.org_id);
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.communications row(s) reference missing organizations.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.appointments a
  WHERE a.client_id IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.clients c
      WHERE c.org_id = a.org_id AND c.id = a.client_id
    );
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.appointments row(s) have missing or cross-org client_id.', bad_count;
  END IF;

  SELECT count(*) INTO bad_count
  FROM public.communications m
  WHERE m.client_id IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.clients c
      WHERE c.org_id = m.org_id AND c.id = m.client_id
    );
  IF bad_count > 0 THEN
    RAISE EXCEPTION 'Migration 41 aborted: % public.communications row(s) have missing or cross-org client_id.', bad_count;
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3. Enforce org_id NOT NULL, uniqueness, FKs, checks, and indexes
-- ---------------------------------------------------------------------------

ALTER TABLE public.clients
  ALTER COLUMN org_id SET NOT NULL;

ALTER TABLE public.appointments
  ALTER COLUMN org_id SET NOT NULL;

ALTER TABLE public.communications
  ALTER COLUMN org_id SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'clients_org_id_nonempty_check'
      AND conrelid = 'public.clients'::regclass
  ) THEN
    ALTER TABLE public.clients
      ADD CONSTRAINT clients_org_id_nonempty_check CHECK (btrim(org_id) <> '');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_org_id_nonempty_check'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_org_id_nonempty_check CHECK (btrim(org_id) <> '');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'communications_org_id_nonempty_check'
      AND conrelid = 'public.communications'::regclass
  ) THEN
    ALTER TABLE public.communications
      ADD CONSTRAINT communications_org_id_nonempty_check CHECK (btrim(org_id) <> '');
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'clients_org_id_id_unique'
      AND conrelid = 'public.clients'::regclass
  ) THEN
    ALTER TABLE public.clients
      ADD CONSTRAINT clients_org_id_id_unique UNIQUE (org_id, id);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_org_id_id_unique'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_org_id_id_unique UNIQUE (org_id, id);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'clients_org_id_fkey'
      AND conrelid = 'public.clients'::regclass
  ) THEN
    ALTER TABLE public.clients
      ADD CONSTRAINT clients_org_id_fkey
      FOREIGN KEY (org_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_org_id_fkey'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_org_id_fkey
      FOREIGN KEY (org_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'communications_org_id_fkey'
      AND conrelid = 'public.communications'::regclass
  ) THEN
    ALTER TABLE public.communications
      ADD CONSTRAINT communications_org_id_fkey
      FOREIGN KEY (org_id) REFERENCES public.organizations(id) ON DELETE CASCADE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_org_client_fkey'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_org_client_fkey
      FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'communications_org_client_fkey'
      AND conrelid = 'public.communications'::regclass
  ) THEN
    ALTER TABLE public.communications
      ADD CONSTRAINT communications_org_client_fkey
      FOREIGN KEY (org_id, client_id) REFERENCES public.clients(org_id, id) ON DELETE RESTRICT;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_price_nonnegative_check'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_price_nonnegative_check
      CHECK (price_charged >= 0 AND (final_price IS NULL OR final_price >= 0));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_time_order_check'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_time_order_check
      CHECK (start_time IS NULL OR end_time IS NULL OR end_time >= start_time);
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS clients_org_active_idx
  ON public.clients (org_id)
  WHERE is_deleted = false;

CREATE INDEX IF NOT EXISTS appointments_org_client_idx
  ON public.appointments (org_id, client_id);

CREATE INDEX IF NOT EXISTS appointments_org_start_time_idx
  ON public.appointments (org_id, start_time)
  WHERE is_deleted = false;

CREATE INDEX IF NOT EXISTS communications_org_client_idx
  ON public.communications (org_id, client_id);

CREATE INDEX IF NOT EXISTS communications_org_sent_at_idx
  ON public.communications (org_id, sent_at DESC)
  WHERE is_deleted = false;

-- ---------------------------------------------------------------------------
-- 4. Least-privilege grants, RLS (excluding platform 'su'), and Realtime
-- ---------------------------------------------------------------------------

REVOKE ALL ON TABLE public.clients, public.appointments, public.communications FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.clients, public.appointments, public.communications TO authenticated;
GRANT ALL ON TABLE public.clients, public.appointments, public.communications TO service_role;

ALTER TABLE public.clients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communications ENABLE ROW LEVEL SECURITY;

-- clients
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

-- appointments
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

-- communications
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

-- Ensure Realtime publication includes the three tables idempotently.
DO $$
DECLARE
  tbl text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH tbl IN ARRAY ARRAY['clients', 'appointments', 'communications'] LOOP
      IF NOT EXISTS (
        SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = tbl
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      END IF;
    END LOOP;
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Revoke PUBLIC/client EXECUTE on SECURITY DEFINER trigger functions
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION public.on_appointment_changes() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.on_client_changes() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.on_communication_created() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_max_active_shops() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.initialize_organization_storage() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_crash_report_update() FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. Tighten pre-36 function search_path settings to include pg_temp
--    and revoke PUBLIC/anon EXECUTE on legacy auth helper functions
-- ---------------------------------------------------------------------------

ALTER FUNCTION public.current_org_id() SET search_path = public, pg_temp;
ALTER FUNCTION public.is_org_admin() SET search_path = public, pg_temp;
ALTER FUNCTION public.is_platform_admin() SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.current_org_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_org_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_platform_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.current_org_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_org_admin() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_platform_admin() TO authenticated, service_role;

ALTER FUNCTION public.guard_crash_report_update() SET search_path = public, pg_temp;
ALTER FUNCTION public.guard_claimed_shop_request_update() SET search_path = public, pg_temp;
ALTER FUNCTION public.store_crash_report(text, text, text, text, text, text, text, uuid, text) SET search_path = public, pg_temp;
ALTER FUNCTION public.claim_crash_alert(text, integer, text, boolean) SET search_path = public, pg_temp;
ALTER FUNCTION public.promote_platform_admin(text) SET search_path = public, auth, pg_temp;
ALTER FUNCTION public.storage_warning_level(bigint, bigint) SET search_path = public, pg_temp;

-- ---------------------------------------------------------------------------
-- 7. Add SQL-layer actor validation to media_delete_record (defense-in-depth;
--    preserves exact 4-arg signature, lock order, and cross-org non-disclosure)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.media_delete_record(
  p_media_id uuid,
  p_organization_id text,
  p_actor_id uuid DEFAULT NULL,
  p_actor_role text DEFAULT 'user'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  m public.media_objects%ROWTYPE;
  caller_row public.users%ROWTYPE;
  released bigint;
  effective_role text;
BEGIN
  -- Lock order step 1: organization_storage_usage.
  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'organization_missing');
  END IF;

  -- Lock order step 2: media_objects (cross-org lookups return not_found).
  SELECT * INTO m
  FROM public.media_objects
  WHERE id = p_media_id
    AND organization_id = p_organization_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  -- Enforce active shop membership & owner-or-admin privilege when actor supplied.
  IF p_actor_id IS NOT NULL THEN
    SELECT * INTO caller_row
    FROM public.users
    WHERE id = p_actor_id;

    IF NOT FOUND
      OR caller_row.is_deleted = true
      OR caller_row.org_id IS DISTINCT FROM m.organization_id
      OR lower(btrim(caller_row.role)) NOT IN ('admin', 'artist')
      OR (lower(btrim(caller_row.role)) <> 'admin' AND m.uploaded_by IS DISTINCT FROM p_actor_id)
    THEN
      RETURN jsonb_build_object('status', 'not_allowed');
    END IF;

    effective_role := lower(btrim(caller_row.role));
  ELSE
    effective_role := COALESCE(NULLIF(btrim(COALESCE(p_actor_role, '')), ''), 'system');
  END IF;

  released := m.total_size_bytes;

  UPDATE public.organization_storage_usage
  SET storage_used_bytes = GREATEST(0, storage_used_bytes - released),
      updated_at = now()
  WHERE organization_id = p_organization_id;

  DELETE FROM public.media_objects WHERE id = m.id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, media_id, object_key, details
  ) VALUES (
    p_organization_id, p_actor_id, effective_role, 'media_deleted', m.id, m.object_key,
    jsonb_build_object(
      'released_bytes', released,
      'file_size_bytes', m.file_size_bytes,
      'thumbnail_size_bytes', m.thumbnail_size_bytes,
      'thumbnail_object_key', m.thumbnail_object_key,
      'media_category', m.media_category
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'released_bytes', released,
    'object_key', m.object_key,
    'thumbnail_object_key', m.thumbnail_object_key
  );
END;
$$;

REVOKE ALL ON FUNCTION public.media_delete_record(uuid, text, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.media_delete_record(uuid, text, uuid, text) TO service_role;
