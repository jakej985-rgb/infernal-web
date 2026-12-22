-- Platform admins (role su) run the whole app: shop requests and the platform
-- admin team. Shop admins (role admin) manage users and settings inside their
-- own shop only.
--
-- 1. Shop-admin user policies no longer touch su rows. A shop admin cannot
--    create, edit, promote or demote a platform admin.
-- 2. Platform admins can list and add platform admin profiles. New platform
--    admins are not tied to a shop (org_id is null). Client sessions cannot
--    edit platform admin profiles; role changes go through
--    promote_platform_admin (service role only).
-- 3. promote_platform_admin(email) grants the su role to an existing auth
--    account. It is callable by the service role only and is idempotent.

DROP POLICY IF EXISTS "users_insert_by_org_admin" ON public.users;
CREATE POLICY "users_insert_by_org_admin"
ON public.users
FOR INSERT
TO authenticated
WITH CHECK (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND lower(role) <> 'su'
);

DROP POLICY IF EXISTS "users_update_by_org_admin" ON public.users;
CREATE POLICY "users_update_by_org_admin"
ON public.users
FOR UPDATE
TO authenticated
USING (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND lower(role) <> 'su'
)
WITH CHECK (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND lower(role) <> 'su'
);

DROP POLICY IF EXISTS "platform_admins_select_platform_admins" ON public.users;
CREATE POLICY "platform_admins_select_platform_admins"
ON public.users
FOR SELECT
TO authenticated
USING (
  public.is_platform_admin()
  AND lower(role) = 'su'
);

DROP POLICY IF EXISTS "platform_admins_insert_platform_admins" ON public.users;
CREATE POLICY "platform_admins_insert_platform_admins"
ON public.users
FOR INSERT
TO authenticated
WITH CHECK (
  public.is_platform_admin()
  AND lower(role) = 'su'
  AND org_id IS NULL
);

-- Grant the platform admin role to an auth account that already exists.
-- Returns false and changes nothing when no matching auth account exists.
CREATE OR REPLACE FUNCTION public.promote_platform_admin(p_email text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  normalized_email text := lower(btrim(coalesce(p_email, '')));
  target_id text;
  current_role text;
  current_deleted boolean;
BEGIN
  IF normalized_email = '' THEN
    RETURN false;
  END IF;

  SELECT id::text INTO target_id
  FROM auth.users
  WHERE lower(email) = normalized_email
  LIMIT 1;

  IF target_id IS NULL THEN
    RETURN false;
  END IF;

  SELECT lower(role), is_deleted INTO current_role, current_deleted
  FROM public.users
  WHERE id::text = target_id;

  IF FOUND THEN
    IF current_role = 'su' AND current_deleted = false THEN
      RETURN true;
    END IF;
    UPDATE public.users
    SET role = 'su', is_deleted = false, updated_at = now()
    WHERE id::text = target_id;
  ELSE
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'users'
        AND column_name = 'id' AND data_type = 'uuid'
    ) THEN
      INSERT INTO public.users (
        id, org_id, email, username, display_name, role, hourly_rate,
        is_deleted, created_at, updated_at
      )
      VALUES (
        target_id::uuid, NULL, normalized_email, split_part(normalized_email, '@', 1),
        split_part(normalized_email, '@', 1), 'su', 0, false, now(), now()
      );
    ELSE
      INSERT INTO public.users (
        id, org_id, email, username, display_name, role, hourly_rate,
        is_deleted, created_at, updated_at
      )
      VALUES (
        target_id, NULL, normalized_email, split_part(normalized_email, '@', 1),
        split_part(normalized_email, '@', 1), 'su', 0, false, now(), now()
      );
    END IF;
  END IF;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.promote_platform_admin(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promote_platform_admin(text) FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promote_platform_admin(text) TO service_role;

-- Promote the main platform admin now if the auth account already exists.
-- If the account does not exist yet, this is a safe no-op. Run
-- `npm run setup:platform-admin` after creating the account.
SELECT public.promote_platform_admin('admin.ink.steel@gmail.com');
