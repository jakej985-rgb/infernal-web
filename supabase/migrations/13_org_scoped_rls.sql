-- Replace the public RLS policies created in 12_integration_secrets.sql with
-- policies scoped to the signed-in user and their organization.
--
-- Anonymous shop-request submit, lookup and claim now run through the
-- submit-shop-request and claim-shop-request Edge Functions. These functions
-- use the service role, so no anonymous table access is needed.

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Org ID of the signed-in user. SECURITY DEFINER so the lookup on users does
-- not recurse into the users RLS policies.
CREATE OR REPLACE FUNCTION public.current_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT org_id
  FROM public.users
  WHERE id::text = auth.uid()::text
    AND is_deleted = false
  LIMIT 1;
$$;

-- True when the signed-in user is an admin of their own org.
CREATE OR REPLACE FUNCTION public.is_org_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.users
    WHERE id::text = auth.uid()::text
      AND is_deleted = false
      AND lower(role) IN ('su', 'admin', 'owner')
  );
$$;

-- True when the signed-in user is a platform super admin (reviews shop requests).
CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.users
    WHERE id::text = auth.uid()::text
      AND is_deleted = false
      AND lower(role) = 'su'
  );
$$;

-- ---------------------------------------------------------------------------
-- Drop the old public policies
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "Allow public access to requests" ON public.requests;
DROP POLICY IF EXISTS "Allow public access to organizations" ON public.organizations;
DROP POLICY IF EXISTS "Allow public access to settings" ON public.settings;
DROP POLICY IF EXISTS "Allow public access to users" ON public.users;

-- ---------------------------------------------------------------------------
-- organizations: members read their own org. Org admins update it.
-- Insert is done by the claim-shop-request Edge Function (service role).
-- ---------------------------------------------------------------------------

ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "org_members_select_organization" ON public.organizations;
CREATE POLICY "org_members_select_organization"
ON public.organizations
FOR SELECT
TO authenticated
USING (id = public.current_org_id());

DROP POLICY IF EXISTS "org_members_update_organization" ON public.organizations;
DROP POLICY IF EXISTS "org_admins_update_organization" ON public.organizations;
CREATE POLICY "org_admins_update_organization"
ON public.organizations
FOR UPDATE
TO authenticated
USING (id = public.current_org_id() AND public.is_org_admin())
WITH CHECK (id = public.current_org_id() AND public.is_org_admin());

-- ---------------------------------------------------------------------------
-- settings: members read their own org settings. Org admins write them.
-- ---------------------------------------------------------------------------

ALTER TABLE public.settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "org_members_select_settings" ON public.settings;
CREATE POLICY "org_members_select_settings"
ON public.settings
FOR SELECT
TO authenticated
USING (org_id = public.current_org_id());

DROP POLICY IF EXISTS "org_members_insert_settings" ON public.settings;
DROP POLICY IF EXISTS "org_admins_insert_settings" ON public.settings;
CREATE POLICY "org_admins_insert_settings"
ON public.settings
FOR INSERT
TO authenticated
WITH CHECK (org_id = public.current_org_id() AND public.is_org_admin());

DROP POLICY IF EXISTS "org_members_update_settings" ON public.settings;
DROP POLICY IF EXISTS "org_admins_update_settings" ON public.settings;
CREATE POLICY "org_admins_update_settings"
ON public.settings
FOR UPDATE
TO authenticated
USING (org_id = public.current_org_id() AND public.is_org_admin())
WITH CHECK (org_id = public.current_org_id() AND public.is_org_admin());

-- ---------------------------------------------------------------------------
-- users: members read their own org rows. Org admins add and edit users in
-- their own org. Nobody can grant the 'su' role through these policies.
-- ---------------------------------------------------------------------------

ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "users_select_self_or_same_org" ON public.users;
CREATE POLICY "users_select_self_or_same_org"
ON public.users
FOR SELECT
TO authenticated
USING (
  id::text = auth.uid()::text
  OR org_id = public.current_org_id()
);

DROP POLICY IF EXISTS "users_insert_by_org_admin" ON public.users;
CREATE POLICY "users_insert_by_org_admin"
ON public.users
FOR INSERT
TO authenticated
WITH CHECK (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND (lower(role) <> 'su' OR public.is_platform_admin())
);

DROP POLICY IF EXISTS "users_update_by_org_admin" ON public.users;
CREATE POLICY "users_update_by_org_admin"
ON public.users
FOR UPDATE
TO authenticated
USING (
  org_id = public.current_org_id()
  AND public.is_org_admin()
)
WITH CHECK (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND (lower(role) <> 'su' OR public.is_platform_admin())
);

-- ---------------------------------------------------------------------------
-- requests: only platform super admins read, create and review requests from
-- the client. Public submit, lookup and claim go through Edge Functions.
-- ---------------------------------------------------------------------------

ALTER TABLE public.requests ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "platform_admin_select_requests" ON public.requests;
CREATE POLICY "platform_admin_select_requests"
ON public.requests
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admin_insert_requests" ON public.requests;
CREATE POLICY "platform_admin_insert_requests"
ON public.requests
FOR INSERT
TO authenticated
WITH CHECK (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admin_update_requests" ON public.requests;
CREATE POLICY "platform_admin_update_requests"
ON public.requests
FOR UPDATE
TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());
