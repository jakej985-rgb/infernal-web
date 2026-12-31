-- Migration 57: Sub-shops & independent contractors — Phase 1 (Option A).
-- Design decisions:
--   1. Separate child rows in public.organizations (parent_org_id + org_type + slug).
--      Max hierarchy depth is 1; children have full RLS/R2/OAuth/portfolio isolation.
--   2. Separate accounts for v1 (users.org_id unchanged — zero blast radius to RLS).
--   3. Lifecycle safety:
--        * Suspending a parent 'shop' cascades ONLY to active 'sub_shop' children
--          (never to independent 'contractor' children).
--        * Deleting/purging a parent 'shop' is blocked while any child orgs remain
--          (detach via 'detach' action or individually schedule/purge children first).
--   4. Quotas:
--        * Standalone 'shop' orgs count against platform_settings.max_active_shops.
--        * Child 'sub_shop' / 'contractor' orgs count against the parent shop's
--          max_sub_shops / max_contractors caps.
--        * Optional platform_settings.max_total_active_orgs bounds total active orgs.
--   5. Parent admins get only a narrow summary RPC (list_my_child_orgs) with zero
--      access to child clients, documents, ID scans, or external drives.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Optional global safety cap on platform_settings
-- ---------------------------------------------------------------------------

ALTER TABLE public.platform_settings
  ADD COLUMN IF NOT EXISTS max_total_active_orgs integer;

ALTER TABLE public.platform_settings
  DROP CONSTRAINT IF EXISTS platform_settings_max_total_active_orgs_check;
ALTER TABLE public.platform_settings
  ADD CONSTRAINT platform_settings_max_total_active_orgs_check
  CHECK (max_total_active_orgs IS NULL OR max_total_active_orgs >= 0);

-- ---------------------------------------------------------------------------
-- 2. Hierarchy, type, slug, and per-parent cap columns on organizations
-- ---------------------------------------------------------------------------

ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS parent_org_id text REFERENCES public.organizations(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS org_type text NOT NULL DEFAULT 'shop',
  ADD COLUMN IF NOT EXISTS slug text,
  ADD COLUMN IF NOT EXISTS max_sub_shops integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS max_contractors integer NOT NULL DEFAULT 0;

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_org_type_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_org_type_check
  CHECK (org_type IN ('shop', 'sub_shop', 'contractor'));

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_slug_format_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_slug_format_check
  CHECK (slug IS NULL OR slug ~ '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_max_sub_shops_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_max_sub_shops_check
  CHECK (max_sub_shops >= 0);

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_max_contractors_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_max_contractors_check
  CHECK (max_contractors >= 0);

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_no_self_parent;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_no_self_parent
  CHECK (parent_org_id IS NULL OR parent_org_id <> id);

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_type_parent_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_type_parent_check
  CHECK (
    (org_type = 'shop' AND parent_org_id IS NULL)
    OR (org_type IN ('sub_shop', 'contractor') AND parent_org_id IS NOT NULL)
  );

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_admin_must_be_shop;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_admin_must_be_shop
  CHECK (upper(btrim(id)) <> 'ADMIN' OR (org_type = 'shop' AND parent_org_id IS NULL));

CREATE UNIQUE INDEX IF NOT EXISTS organizations_slug_unique_idx
  ON public.organizations (lower(slug))
  WHERE slug IS NOT NULL;

CREATE INDEX IF NOT EXISTS organizations_parent_type_status_idx
  ON public.organizations (parent_org_id, org_type, status)
  WHERE parent_org_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 3. Extend lifecycle event audit CHECK to allow 'detach'
-- ---------------------------------------------------------------------------

ALTER TABLE public.organization_lifecycle_events
  DROP CONSTRAINT IF EXISTS organization_lifecycle_events_action_check;
ALTER TABLE public.organization_lifecycle_events
  ADD CONSTRAINT organization_lifecycle_events_action_check
  CHECK (action IN ('suspend', 'reactivate', 'schedule_delete', 'cancel_delete', 'restore', 'detach'));

-- ---------------------------------------------------------------------------
-- 4. Hierarchy depth guard trigger (strict max depth = 1)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.enforce_organization_hierarchy()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_parent public.organizations%ROWTYPE;
  v_child_count integer;
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.org_type = 'shop' AND NEW.org_type <> 'shop' THEN
    SELECT count(*) INTO v_child_count
    FROM public.organizations
    WHERE parent_org_id = NEW.id;
    IF v_child_count > 0 THEN
      RAISE EXCEPTION 'Cannot change shop % to % while % child organization(s) are attached.',
        NEW.id, NEW.org_type, v_child_count
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  IF NEW.parent_org_id IS NULL THEN
    RETURN NEW;
  END IF;

  IF upper(btrim(NEW.parent_org_id)) = 'ADMIN' THEN
    RAISE EXCEPTION 'Platform ADMIN organization cannot own child organizations.'
      USING ERRCODE = 'P0001';
  END IF;

  SELECT * INTO v_parent
  FROM public.organizations
  WHERE id = NEW.parent_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Parent organization % does not exist.', NEW.parent_org_id
      USING ERRCODE = 'P0001';
  END IF;

  IF v_parent.org_type <> 'shop' OR v_parent.parent_org_id IS NOT NULL THEN
    RAISE EXCEPTION 'Nested child organizations are not allowed (parent % must be a top-level shop).',
      NEW.parent_org_id
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.enforce_organization_hierarchy()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS organizations_enforce_hierarchy ON public.organizations;
CREATE TRIGGER organizations_enforce_hierarchy
BEFORE INSERT OR UPDATE OF parent_org_id, org_type ON public.organizations
FOR EACH ROW
EXECUTE FUNCTION public.enforce_organization_hierarchy();

-- ---------------------------------------------------------------------------
-- 5. Updated quota trigger: standalone limit + per-parent limits + global cap
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.enforce_max_active_shops()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_max_shops integer;
  v_max_total integer;
  v_total_active integer;
  v_standalone_active integer;
  v_parent public.organizations%ROWTYPE;
  v_parent_cap integer;
  v_child_active integer;
BEGIN
  IF NEW.status IS DISTINCT FROM 'active' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE'
     AND OLD.status = 'active'
     AND OLD.org_type = NEW.org_type
     AND OLD.parent_org_id IS NOT DISTINCT FROM NEW.parent_org_id
  THEN
    RETURN NEW;
  END IF;

  -- Serialize concurrent INSERTs, reactivations, and detaches on singleton settings row.
  SELECT max_active_shops, max_total_active_orgs
    INTO v_max_shops, v_max_total
  FROM public.platform_settings
  WHERE id = 1
  FOR UPDATE;

  IF v_max_shops IS NULL THEN
    v_max_shops := 1;
  END IF;

  -- Optional global safety ceiling across all active organizations (shop + children).
  IF v_max_total IS NOT NULL THEN
    SELECT count(*) INTO v_total_active
    FROM public.organizations
    WHERE status = 'active'
      AND (TG_OP = 'INSERT' OR id <> NEW.id);

    IF v_total_active >= v_max_total THEN
      RAISE EXCEPTION 'Maximum total active organizations reached (% of %). Raise max_total_active_orgs before activating another organization.',
        v_total_active, v_max_total
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  -- Top-level standalone shops count against platform_settings.max_active_shops.
  IF NEW.org_type = 'shop' THEN
    SELECT count(*) INTO v_standalone_active
    FROM public.organizations
    WHERE status = 'active'
      AND org_type = 'shop'
      AND (TG_OP = 'INSERT' OR id <> NEW.id);

    IF v_standalone_active >= v_max_shops THEN
      RAISE EXCEPTION 'Maximum active shops reached (% of %). Raise the shop limit before activating another shop.',
        v_standalone_active, v_max_shops
        USING ERRCODE = 'P0001';
    END IF;

    RETURN NEW;
  END IF;

  -- Child orgs ('sub_shop' / 'contractor') count against their parent shop's cap.
  SELECT * INTO v_parent
  FROM public.organizations
  WHERE id = NEW.parent_org_id
  FOR UPDATE;

  IF NOT FOUND OR v_parent.org_type <> 'shop' THEN
    RAISE EXCEPTION 'Parent shop % not found or invalid.', NEW.parent_org_id
      USING ERRCODE = 'P0001';
  END IF;

  v_parent_cap := CASE
    WHEN NEW.org_type = 'sub_shop' THEN v_parent.max_sub_shops
    ELSE v_parent.max_contractors
  END;

  SELECT count(*) INTO v_child_active
  FROM public.organizations
  WHERE parent_org_id = NEW.parent_org_id
    AND org_type = NEW.org_type
    AND status = 'active'
    AND (TG_OP = 'INSERT' OR id <> NEW.id);

  IF v_child_active >= v_parent_cap THEN
    RAISE EXCEPTION 'Maximum active % organizations reached for parent % (% of %).',
      NEW.org_type, NEW.parent_org_id, v_child_active, v_parent_cap
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.enforce_max_active_shops()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS organizations_enforce_max_active_shops ON public.organizations;
CREATE TRIGGER organizations_enforce_max_active_shops
BEFORE INSERT OR UPDATE OF status, org_type, parent_org_id ON public.organizations
FOR EACH ROW
EXECUTE FUNCTION public.enforce_max_active_shops();

-- ---------------------------------------------------------------------------
-- 6. Updated set_organization_status: detach + selective sub_shop suspend cascade
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.set_organization_status(
  p_org_id text,
  p_action text,
  p_actor_id uuid,
  p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_actor public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
  v_action text := lower(btrim(COALESCE(p_action, '')));
  v_reason text := left(NULLIF(btrim(COALESCE(p_reason, '')), ''), 500);
  v_next_status text;
  v_next_org_type text;
  v_next_parent_org_id text;
  v_suspended_at timestamptz;
  v_suspended_by uuid;
  v_suspend_reason text;
  v_delete_requested_at timestamptz;
  v_delete_requested_by uuid;
  v_scheduled_delete_at timestamptz;
  v_child public.organizations%ROWTYPE;
  v_cascaded jsonb := '[]'::jsonb;
  v_child_count integer := 0;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  IF upper(btrim(p_org_id)) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'protected_org');
  END IF;

  IF v_action NOT IN ('suspend', 'reactivate', 'schedule_delete', 'cancel_delete', 'restore', 'detach') THEN
    RETURN jsonb_build_object('status', 'invalid_action');
  END IF;

  SELECT * INTO v_actor
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_actor.is_deleted = true
    OR lower(btrim(COALESCE(v_actor.role, ''))) <> 'su'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  v_next_status := v_org.status;
  v_next_org_type := v_org.org_type;
  v_next_parent_org_id := v_org.parent_org_id;
  v_suspended_at := v_org.suspended_at;
  v_suspended_by := v_org.suspended_by;
  v_suspend_reason := v_org.suspend_reason;
  v_delete_requested_at := v_org.delete_requested_at;
  v_delete_requested_by := v_org.delete_requested_by;
  v_scheduled_delete_at := v_org.scheduled_delete_at;

  IF v_action = 'detach' THEN
    IF v_org.parent_org_id IS NULL THEN
      RETURN jsonb_build_object('status', 'already_standalone', 'org_id', p_org_id);
    END IF;
    v_next_org_type := 'shop';
    v_next_parent_org_id := NULL;
  ELSIF v_action = 'suspend' THEN
    v_next_status := 'suspended';
    v_suspended_at := v_now;
    v_suspended_by := p_actor_id;
    v_suspend_reason := COALESCE(v_reason, v_suspend_reason);
    v_delete_requested_at := NULL;
    v_delete_requested_by := NULL;
    v_scheduled_delete_at := NULL;
  ELSIF v_action IN ('reactivate', 'restore') THEN
    v_next_status := 'active';
    v_suspended_at := NULL;
    v_suspended_by := NULL;
    v_suspend_reason := NULL;
    v_delete_requested_at := NULL;
    v_delete_requested_by := NULL;
    v_scheduled_delete_at := NULL;
  ELSIF v_action = 'schedule_delete' THEN
    v_next_status := 'pending_delete';
    v_suspended_at := COALESCE(v_suspended_at, v_now);
    v_suspended_by := COALESCE(v_suspended_by, p_actor_id);
    v_suspend_reason := COALESCE(v_reason, v_suspend_reason);
    v_delete_requested_at := v_now;
    v_delete_requested_by := p_actor_id;
    v_scheduled_delete_at := v_now + interval '30 days';
  ELSIF v_action = 'cancel_delete' THEN
    v_next_status := 'suspended';
    v_delete_requested_at := NULL;
    v_delete_requested_by := NULL;
    v_scheduled_delete_at := NULL;
  END IF;

  BEGIN
    UPDATE public.organizations
    SET status = v_next_status,
        org_type = v_next_org_type,
        parent_org_id = v_next_parent_org_id,
        suspended_at = v_suspended_at,
        suspended_by = v_suspended_by,
        suspend_reason = v_suspend_reason,
        delete_requested_at = v_delete_requested_at,
        delete_requested_by = v_delete_requested_by,
        scheduled_delete_at = v_scheduled_delete_at,
        updated_at = v_now
    WHERE id = p_org_id;
  EXCEPTION
    WHEN SQLSTATE 'P0001' THEN
      RETURN jsonb_build_object(
        'status', 'max_active_shops_reached',
        'message', SQLERRM
      );
  END;

  IF to_regclass('public.storage_providers') IS NOT NULL AND v_action <> 'detach' THEN
    IF v_next_status = 'active' THEN
      UPDATE public.storage_providers
      SET allow_new_uploads = true,
          updated_at = v_now
      WHERE organization_id = p_org_id
        AND is_active = true;
    ELSE
      UPDATE public.storage_providers
      SET allow_new_uploads = false,
          updated_at = v_now
      WHERE organization_id = p_org_id
        AND allow_new_uploads = true;
    END IF;
  END IF;

  -- Cascade 'suspend' ONLY to active 'sub_shop' children; never auto-suspend or
  -- auto-delete independent 'contractor' organizations.
  IF v_action = 'suspend' AND v_org.org_type = 'shop' THEN
    FOR v_child IN
      SELECT *
      FROM public.organizations
      WHERE parent_org_id = p_org_id
        AND org_type = 'sub_shop'
        AND status = 'active'
      ORDER BY id
      FOR UPDATE
    LOOP
      UPDATE public.organizations
      SET status = 'suspended',
          suspended_at = v_now,
          suspended_by = p_actor_id,
          suspend_reason = COALESCE(v_reason, 'Parent shop suspended'),
          delete_requested_at = NULL,
          delete_requested_by = NULL,
          scheduled_delete_at = NULL,
          updated_at = v_now
      WHERE id = v_child.id;

      IF to_regclass('public.storage_providers') IS NOT NULL THEN
        UPDATE public.storage_providers
        SET allow_new_uploads = false,
            updated_at = v_now
        WHERE organization_id = v_child.id
          AND allow_new_uploads = true;
      END IF;

      INSERT INTO public.organization_lifecycle_events (
        organization_id, action, actor_id, reason, previous_status, next_status, scheduled_delete_at, created_at
      ) VALUES (
        v_child.id, 'suspend', p_actor_id,
        COALESCE(v_reason, 'Parent shop suspended'),
        v_child.status, 'suspended', NULL, v_now
      );

      v_cascaded := v_cascaded || jsonb_build_array(v_child.id);
    END LOOP;
  END IF;

  SELECT count(*) INTO v_child_count
  FROM public.organizations
  WHERE parent_org_id = p_org_id;

  INSERT INTO public.organization_lifecycle_events (
    organization_id,
    action,
    actor_id,
    reason,
    previous_status,
    next_status,
    scheduled_delete_at,
    created_at
  ) VALUES (
    p_org_id,
    v_action,
    p_actor_id,
    v_reason,
    v_org.status,
    v_next_status,
    v_scheduled_delete_at,
    v_now
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'org_id', p_org_id,
    'org_type', v_next_org_type,
    'parent_org_id', v_next_parent_org_id,
    'org_status', v_next_status,
    'previous_status', v_org.status,
    'suspended_at', v_suspended_at,
    'suspend_reason', v_suspend_reason,
    'delete_requested_at', v_delete_requested_at,
    'scheduled_delete_at', v_scheduled_delete_at,
    'cascaded_sub_shops', v_cascaded,
    'child_org_count', v_child_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_organization_status(text, text, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_organization_status(text, text, uuid, text)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 7. Updated purge_due_organization: block parent purge while children remain
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.purge_due_organization(
  p_org_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_org public.organizations%ROWTYPE;
  v_child_count bigint := 0;
  v_media_count bigint := 0;
  v_doc_count bigint := 0;
  v_id_scan_count bigint := 0;
  v_portfolio_count bigint := 0;
  v_auth_user_ids jsonb := '[]'::jsonb;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  IF upper(btrim(p_org_id)) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'protected_org');
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found', 'org_id', p_org_id);
  END IF;

  IF v_org.status <> 'pending_delete' THEN
    RETURN jsonb_build_object(
      'status', 'not_pending_delete',
      'org_id', p_org_id,
      'org_status', v_org.status
    );
  END IF;

  IF v_org.scheduled_delete_at IS NULL OR v_org.scheduled_delete_at > v_now THEN
    RETURN jsonb_build_object(
      'status', 'not_due',
      'org_id', p_org_id,
      'scheduled_delete_at', v_org.scheduled_delete_at
    );
  END IF;

  -- Safety gate: never cascade-delete or orphan child sub-shops/contractors.
  SELECT count(*) INTO v_child_count
  FROM public.organizations
  WHERE parent_org_id = p_org_id;

  IF v_child_count > 0 THEN
    RETURN jsonb_build_object(
      'status', 'skipped_child_orgs_remaining',
      'org_id', p_org_id,
      'child_count', v_child_count
    );
  END IF;

  SELECT count(*) INTO v_media_count
  FROM public.media_objects
  WHERE organization_id = p_org_id;

  SELECT count(*) INTO v_doc_count
  FROM public.client_documents
  WHERE organization_id = p_org_id;

  SELECT count(*) INTO v_id_scan_count
  FROM public.client_id_scans
  WHERE organization_id = p_org_id;

  IF v_media_count > 0 OR v_doc_count > 0 OR v_id_scan_count > 0 THEN
    RETURN jsonb_build_object(
      'status', 'skipped_r2_objects_remaining',
      'org_id', p_org_id,
      'media_count', v_media_count,
      'doc_count', v_doc_count,
      'id_scan_count', v_id_scan_count
    );
  END IF;

  SELECT count(*) INTO v_portfolio_count
  FROM public.portfolio_items
  WHERE organization_id = p_org_id;

  SELECT COALESCE(jsonb_agg(u.id), '[]'::jsonb) INTO v_auth_user_ids
  FROM public.users u
  WHERE u.org_id = p_org_id
    AND lower(btrim(COALESCE(u.role, ''))) <> 'su';

  INSERT INTO public.pending_auth_user_deletions (user_id, org_id, next_attempt_at, updated_at)
  SELECT u.id, p_org_id, v_now, v_now
  FROM public.users u
  WHERE u.org_id = p_org_id
    AND lower(btrim(COALESCE(u.role, ''))) <> 'su'
  ON CONFLICT (user_id) DO UPDATE
    SET org_id = EXCLUDED.org_id,
        next_attempt_at = EXCLUDED.next_attempt_at,
        updated_at = EXCLUDED.updated_at;

  DELETE FROM public.document_upload_sessions WHERE organization_id = p_org_id;
  DELETE FROM public.client_documents WHERE organization_id = p_org_id;
  DELETE FROM public.id_scan_upload_sessions WHERE organization_id = p_org_id;
  DELETE FROM public.client_id_scans WHERE organization_id = p_org_id;

  DELETE FROM public.portfolio_provider_secrets WHERE organization_id = p_org_id;
  DELETE FROM public.portfolio_items WHERE organization_id = p_org_id;

  DELETE FROM public.organizations
  WHERE id = p_org_id
    AND status = 'pending_delete';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization % could not be deleted atomically.', p_org_id
      USING ERRCODE = 'P0001';
  END IF;

  RETURN jsonb_build_object(
    'status', 'purged',
    'org_id', p_org_id,
    'portfolio_rows_removed', v_portfolio_count,
    'auth_user_ids', v_auth_user_ids
  );
END;
$$;

REVOKE ALL ON FUNCTION public.purge_due_organization(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_due_organization(text)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 8. Narrow summary RPC for parent shop admins (zero child private data)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.list_my_child_orgs()
RETURNS TABLE (
  id text,
  name text,
  org_type text,
  status text,
  slug text,
  created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_caller public.users%ROWTYPE;
  v_parent public.organizations%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN;
  END IF;

  SELECT * INTO v_caller
  FROM public.users u
  WHERE u.id = auth.uid();

  IF NOT FOUND
     OR v_caller.is_deleted = true
     OR lower(btrim(COALESCE(v_caller.role, ''))) <> 'admin'
     OR v_caller.org_id IS NULL
  THEN
    RETURN;
  END IF;

  SELECT * INTO v_parent
  FROM public.organizations o
  WHERE o.id = v_caller.org_id;

  IF NOT FOUND
     OR v_parent.status <> 'active'
     OR v_parent.org_type <> 'shop'
     OR v_parent.parent_org_id IS NOT NULL
  THEN
    RETURN;
  END IF;

  RETURN QUERY
  SELECT c.id, c.name, c.org_type, c.status, c.slug, c.created_at
  FROM public.organizations c
  WHERE c.parent_org_id = v_parent.id
  ORDER BY c.org_type, c.name, c.id;
END;
$$;

REVOKE ALL ON FUNCTION public.list_my_child_orgs()
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_my_child_orgs()
  TO authenticated, service_role;

COMMIT;
