-- Migration 54: P1 lifecycle remediation (F-001, F-002, F-003).
-- Forward-only migration building on Migrations 52 and 53 without rewriting history.
--
--   * F-001: Enforce organizations.status = 'active' in all Migration 52 portfolio
--            provider RPCs and prevent sync_default_portfolio_storage_provider()
--            from ever setting allow_new_uploads = true for inactive organizations.
--   * F-002: Extend organizations_enforce_max_active_shops trigger from BEFORE INSERT
--            to BEFORE INSERT OR UPDATE OF status so reactivating/restoring a shop
--            cannot bypass platform_settings.max_active_shops (serialized via
--            SELECT ... FROM public.platform_settings WHERE id = 1 FOR UPDATE).
--   * F-003: Add service_role-only atomic purge_due_organization(p_org_id) RPC
--            holding FOR UPDATE on organizations, re-validating status and due date,
--            enforcing R2 object safety gates, deleting RESTRICT child tables +
--            external portfolio DB catalog + org row atomically, and returning
--            non-su auth user IDs for post-commit auth cleanup.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. F-001: Active-organization enforcement in portfolio RPCs & sync helper
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.sync_default_portfolio_storage_provider(
  p_org_id text,
  p_now timestamptz
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_org_status text;
  v_default public.portfolio_provider_secrets%ROWTYPE;
  v_provider_id uuid;
BEGIN
  UPDATE public.storage_providers
  SET is_active = false,
      allow_new_uploads = false,
      updated_at = p_now
  WHERE organization_id = p_org_id
    AND storage_class = 'portfolio'
    AND (is_active = true OR allow_new_uploads = true);

  SELECT status INTO v_org_status
  FROM public.organizations
  WHERE id = p_org_id;

  -- Never activate or re-enable allow_new_uploads for missing/inactive orgs.
  IF v_org_status IS DISTINCT FROM 'active' THEN
    RETURN NULL;
  END IF;

  SELECT * INTO v_default
  FROM public.portfolio_provider_secrets
  WHERE organization_id = p_org_id
    AND is_default = true
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.storage_providers (
    organization_id,
    provider_type,
    storage_class,
    bucket_key,
    is_active,
    allow_new_uploads,
    configuration,
    created_at,
    updated_at
  ) VALUES (
    p_org_id,
    v_default.provider_type,
    'portfolio',
    'portfolio_external',
    true,
    true,
    jsonb_build_object(
      'connection_id', v_default.id,
      'account_label', COALESCE(v_default.account_label, v_default.provider_type)
    ),
    p_now,
    p_now
  )
  RETURNING id INTO v_provider_id;

  RETURN v_provider_id;
END;
$$;

REVOKE ALL ON FUNCTION public.sync_default_portfolio_storage_provider(text, timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sync_default_portfolio_storage_provider(text, timestamptz)
  TO service_role;

CREATE OR REPLACE FUNCTION public.set_shop_portfolio_provider(
  p_org_id text,
  p_provider_type text,
  p_account_label text,
  p_folder_id text,
  p_encrypted_config text,
  p_actor_id uuid,
  p_configuration jsonb DEFAULT '{}'::jsonb,
  p_set_default boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
  v_org_status text;
  v_config jsonb := COALESCE(p_configuration, '{}'::jsonb);
  v_label text := left(NULLIF(btrim(COALESCE(p_account_label, '')), ''), 256);
  v_folder text := left(NULLIF(btrim(COALESCE(p_folder_id, '')), ''), 512);
  v_existing_id uuid;
  v_connection_id uuid;
  v_has_other_default boolean;
  v_make_default boolean;
  v_provider_id uuid;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  IF p_provider_type IS NULL OR p_provider_type NOT IN ('s3_compatible', 'google_drive', 'onedrive') THEN
    RETURN jsonb_build_object('status', 'invalid_provider');
  END IF;

  IF p_encrypted_config IS NULL OR p_encrypted_config NOT LIKE 'gcm:v1:%' THEN
    RETURN jsonb_build_object('status', 'invalid_encrypted_config');
  END IF;

  IF jsonb_typeof(v_config) <> 'object' OR public.storage_config_has_secret_key(v_config) THEN
    RETURN jsonb_build_object('status', 'invalid_configuration');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT status INTO v_org_status
  FROM public.organizations
  WHERE id = p_org_id
  FOR SHARE;

  IF v_org_status IS DISTINCT FROM 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  SELECT id INTO v_existing_id
  FROM public.portfolio_provider_secrets
  WHERE organization_id = p_org_id
    AND provider_type = p_provider_type
    AND COALESCE(lower(btrim(account_label)), '') = COALESCE(lower(v_label), '')
  LIMIT 1;

  SELECT EXISTS (
    SELECT 1
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
      AND is_default = true
      AND (v_existing_id IS NULL OR id <> v_existing_id)
  ) INTO v_has_other_default;

  v_make_default := COALESCE(p_set_default, true) OR NOT v_has_other_default;

  IF v_make_default THEN
    UPDATE public.portfolio_provider_secrets
    SET is_default = false,
        updated_at = v_now
    WHERE organization_id = p_org_id
      AND is_default = true;
  END IF;

  IF v_existing_id IS NOT NULL THEN
    UPDATE public.portfolio_provider_secrets
    SET account_label = v_label,
        folder_id = COALESCE(v_folder, folder_id),
        encrypted_config = p_encrypted_config,
        connected_by = p_actor_id,
        is_default = v_make_default,
        updated_at = v_now
    WHERE id = v_existing_id
    RETURNING id INTO v_connection_id;
  ELSE
    INSERT INTO public.portfolio_provider_secrets (
      organization_id,
      provider_type,
      account_label,
      folder_id,
      encrypted_config,
      connected_by,
      is_default,
      created_at,
      updated_at
    ) VALUES (
      p_org_id,
      p_provider_type,
      v_label,
      v_folder,
      p_encrypted_config,
      p_actor_id,
      v_make_default,
      v_now,
      v_now
    )
    RETURNING id INTO v_connection_id;
  END IF;

  v_provider_id := public.sync_default_portfolio_storage_provider(p_org_id, v_now);

  RETURN jsonb_build_object(
    'status', 'ok',
    'connection_id', v_connection_id,
    'provider_id', v_provider_id,
    'provider_type', p_provider_type,
    'is_default', v_make_default
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_portfolio_provider(text, text, text, text, text, uuid, jsonb, boolean)
  TO service_role;

CREATE OR REPLACE FUNCTION public.set_default_portfolio_provider(
  p_org_id text,
  p_connection_id uuid,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
  v_org_status text;
  v_target public.portfolio_provider_secrets%ROWTYPE;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_connection_id IS NULL OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT status INTO v_org_status
  FROM public.organizations
  WHERE id = p_org_id
  FOR SHARE;

  IF v_org_status IS DISTINCT FROM 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  SELECT * INTO v_target
  FROM public.portfolio_provider_secrets
  WHERE id = p_connection_id
    AND organization_id = p_org_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  UPDATE public.portfolio_provider_secrets
  SET is_default = false,
      updated_at = v_now
  WHERE organization_id = p_org_id
    AND is_default = true;

  UPDATE public.portfolio_provider_secrets
  SET is_default = true,
      updated_at = v_now
  WHERE id = p_connection_id;

  PERFORM public.sync_default_portfolio_storage_provider(p_org_id, v_now);

  RETURN jsonb_build_object('status', 'ok', 'connection_id', p_connection_id);
END;
$$;

REVOKE ALL ON FUNCTION public.set_default_portfolio_provider(text, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_default_portfolio_provider(text, uuid, uuid)
  TO service_role;

CREATE OR REPLACE FUNCTION public.disconnect_shop_portfolio_provider(
  p_org_id text,
  p_actor_id uuid,
  p_connection_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
  v_org_status text;
  v_promote_id uuid;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_actor_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT status INTO v_org_status
  FROM public.organizations
  WHERE id = p_org_id
  FOR SHARE;

  IF v_org_status IS DISTINCT FROM 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  IF p_connection_id IS NULL THEN
    DELETE FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id;
  ELSE
    DELETE FROM public.portfolio_provider_secrets
    WHERE id = p_connection_id
      AND organization_id = p_org_id;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
      AND is_default = true
  ) THEN
    SELECT id INTO v_promote_id
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
    ORDER BY created_at ASC
    LIMIT 1;

    IF v_promote_id IS NOT NULL THEN
      UPDATE public.portfolio_provider_secrets
      SET is_default = true,
          updated_at = v_now
      WHERE id = v_promote_id;
    END IF;
  END IF;

  PERFORM public.sync_default_portfolio_storage_provider(p_org_id, v_now);

  IF NOT EXISTS (
    SELECT 1
    FROM public.portfolio_provider_secrets
    WHERE organization_id = p_org_id
  ) THEN
    UPDATE public.storage_providers
    SET is_active = false,
        allow_new_uploads = false,
        decommissioned_at = COALESCE(decommissioned_at, v_now),
        updated_at = v_now
    WHERE organization_id = p_org_id
      AND storage_class = 'portfolio'
      AND provider_type IN ('s3_compatible', 'google_drive', 'onedrive')
      AND (is_active = true OR allow_new_uploads = true);
  END IF;

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.disconnect_shop_portfolio_provider(text, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.disconnect_shop_portfolio_provider(text, uuid, uuid)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 2. F-002: Enforce max_active_shops on INSERT and UPDATE OF status -> active
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.enforce_max_active_shops()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  allowed integer;
  current_count integer;
BEGIN
  -- Skip quota check when staying non-active or updating an already-active org.
  IF NEW.status IS DISTINCT FROM 'active' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.status = 'active' THEN
    RETURN NEW;
  END IF;

  -- Serialize concurrent INSERTs and reactivations on the singleton settings row.
  SELECT max_active_shops INTO allowed
  FROM public.platform_settings
  WHERE id = 1
  FOR UPDATE;

  IF allowed IS NULL THEN
    allowed := 1;
  END IF;

  SELECT count(*) INTO current_count
  FROM public.organizations
  WHERE status = 'active';

  IF current_count >= allowed THEN
    RAISE EXCEPTION 'Maximum active shops reached (% of %). Raise the shop limit before activating another shop.',
      current_count, allowed
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.enforce_max_active_shops() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS organizations_enforce_max_active_shops ON public.organizations;
CREATE TRIGGER organizations_enforce_max_active_shops
BEFORE INSERT OR UPDATE OF status ON public.organizations
FOR EACH ROW
EXECUTE FUNCTION public.enforce_max_active_shops();

-- Update set_organization_status to return a clean JSON status when the quota
-- trigger rejects reactivation/restore without leaving partial changes behind.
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
  v_suspended_at timestamptz;
  v_suspended_by uuid;
  v_suspend_reason text;
  v_delete_requested_at timestamptz;
  v_delete_requested_by uuid;
  v_scheduled_delete_at timestamptz;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_actor_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  IF upper(btrim(p_org_id)) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'protected_org');
  END IF;

  IF v_action NOT IN ('suspend', 'reactivate', 'schedule_delete', 'cancel_delete', 'restore') THEN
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
  v_suspended_at := v_org.suspended_at;
  v_suspended_by := v_org.suspended_by;
  v_suspend_reason := v_org.suspend_reason;
  v_delete_requested_at := v_org.delete_requested_at;
  v_delete_requested_by := v_org.delete_requested_by;
  v_scheduled_delete_at := v_org.scheduled_delete_at;

  IF v_action = 'suspend' THEN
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

  IF to_regclass('public.storage_providers') IS NOT NULL THEN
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
    'org_status', v_next_status,
    'previous_status', v_org.status,
    'suspended_at', v_suspended_at,
    'suspend_reason', v_suspend_reason,
    'delete_requested_at', v_delete_requested_at,
    'scheduled_delete_at', v_scheduled_delete_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_organization_status(text, text, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_organization_status(text, text, uuid, text)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3. F-003: Atomic service_role-only organization purge RPC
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

  -- Lock the organization row first so concurrent cancel_delete / restore /
  -- duplicate purge invocations serialize cleanly with zero TOCTOU race.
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

  -- Safety gate: never orphan platform R2 objects; require R2 purge first.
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

  -- Delete ON DELETE RESTRICT child tables in FK-safe order.
  -- Any failure raises an exception and rolls back the entire transaction.
  DELETE FROM public.document_upload_sessions WHERE organization_id = p_org_id;
  DELETE FROM public.client_documents WHERE organization_id = p_org_id;
  DELETE FROM public.id_scan_upload_sessions WHERE organization_id = p_org_id;
  DELETE FROM public.client_id_scans WHERE organization_id = p_org_id;

  -- Delete only DB catalog & encrypted credentials for external portfolio
  -- (never deletes customer files on Google Drive, OneDrive, or BYO S3/R2).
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

COMMIT;
