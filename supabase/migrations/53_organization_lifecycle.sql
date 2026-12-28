-- Migration 53: Organization lifecycle (suspend / reactivate / 30-day scheduled delete).
-- Issue #147:
--   * Adds status ('active' | 'suspended' | 'pending_delete') and lifecycle timestamps
--     to public.organizations.
--   * Adds public.organization_lifecycle_events audit table (su read-only, service_role write).
--   * Updates organizations_enforce_max_active_shops to count only status = 'active'.
--   * Updates shop RLS helper functions so leaving 'active' immediately blocks all
--     shop table reads/writes (zero wait for JWT expiry).
--   * Adds get_my_org_status() so suspended users see a clear "Shop Inactive" screen.
--   * Adds service_role-only set_organization_status() RPC with ADMIN self-protection.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Organization lifecycle columns & constraints
-- ---------------------------------------------------------------------------

ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'active',
  ADD COLUMN IF NOT EXISTS suspended_at timestamptz,
  ADD COLUMN IF NOT EXISTS suspended_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS suspend_reason text,
  ADD COLUMN IF NOT EXISTS delete_requested_at timestamptz,
  ADD COLUMN IF NOT EXISTS delete_requested_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS scheduled_delete_at timestamptz;

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_status_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_status_check
  CHECK (status IN ('active', 'suspended', 'pending_delete'));

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_pending_delete_requires_date;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_pending_delete_requires_date
  CHECK (status <> 'pending_delete' OR scheduled_delete_at IS NOT NULL);

CREATE INDEX IF NOT EXISTS organizations_status_delete_idx
  ON public.organizations (status, scheduled_delete_at);

-- ---------------------------------------------------------------------------
-- 2. Lifecycle audit log table
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.organization_lifecycle_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  action text NOT NULL CHECK (action IN ('suspend', 'reactivate', 'schedule_delete', 'cancel_delete', 'restore')),
  actor_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reason text,
  previous_status text NOT NULL,
  next_status text NOT NULL,
  scheduled_delete_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS org_lifecycle_events_org_created_idx
  ON public.organization_lifecycle_events (organization_id, created_at DESC);

ALTER TABLE public.organization_lifecycle_events ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.organization_lifecycle_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.organization_lifecycle_events TO authenticated;
GRANT ALL ON public.organization_lifecycle_events TO service_role;

DROP POLICY IF EXISTS "platform_admins_select_org_lifecycle_events" ON public.organization_lifecycle_events;
CREATE POLICY "platform_admins_select_org_lifecycle_events"
  ON public.organization_lifecycle_events
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.users u
      WHERE u.id = (SELECT auth.uid())
        AND u.is_deleted = false
        AND lower(btrim(COALESCE(u.role, ''))) = 'su'
    )
  );

-- ---------------------------------------------------------------------------
-- 3. Update active shop quota trigger to count only active organizations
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

  IF NEW.status = 'active' AND current_count >= allowed THEN
    RAISE EXCEPTION 'Maximum active shops reached (% of %). Raise the shop limit before adding another shop.',
      current_count, allowed
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Update shop RLS helpers to require organizations.status = 'active'
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.current_shop_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.org_id
  FROM public.users u
  JOIN public.organizations o ON o.id = u.org_id
  WHERE u.id::text = (SELECT auth.uid())::text
    AND u.is_deleted = false
    AND u.org_id IS NOT NULL
    AND btrim(u.org_id) <> ''
    AND lower(btrim(u.role)) IN ('admin', 'artist')
    AND o.status = 'active'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.current_shop_admin_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.org_id
  FROM public.users u
  JOIN public.organizations o ON o.id = u.org_id
  WHERE u.id::text = (SELECT auth.uid())::text
    AND u.is_deleted = false
    AND u.org_id IS NOT NULL
    AND btrim(u.org_id) <> ''
    AND lower(btrim(u.role)) = 'admin'
    AND o.status = 'active'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.assert_actor_is_shop_privileged(
  p_actor_id uuid,
  p_org_id text
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_actor_id IS NULL OR p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RAISE EXCEPTION 'Shop admin authorization required.' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.users u
    JOIN public.organizations o ON o.id = u.org_id
    WHERE u.id = p_actor_id
      AND u.is_deleted = false
      AND u.org_id = p_org_id
      AND lower(btrim(u.role)) = 'admin'
      AND o.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Shop admin authorization required.' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_actor_is_shop_member(
  p_actor_id uuid,
  p_org_id text
)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_actor_id IS NULL OR p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RAISE EXCEPTION 'Active shop membership required.' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.users u
    JOIN public.organizations o ON o.id = u.org_id
    WHERE u.id = p_actor_id
      AND u.is_deleted = false
      AND u.org_id = p_org_id
      AND lower(btrim(u.role)) IN ('admin', 'artist')
      AND o.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Active shop membership required.' USING ERRCODE = '42501';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 5. Safe caller-scoped org status lookup for the Shop Inactive screen
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_my_org_status()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object(
    'org_id', o.id,
    'name', o.name,
    'status', o.status,
    'suspend_reason', o.suspend_reason,
    'suspended_at', o.suspended_at,
    'scheduled_delete_at', o.scheduled_delete_at
  )
  FROM public.users u
  JOIN public.organizations o ON o.id = u.org_id
  WHERE u.id = (SELECT auth.uid())
    AND u.is_deleted = false
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_my_org_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_org_status() TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6. Platform admin atomic lifecycle RPC (service_role only)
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

COMMIT;
