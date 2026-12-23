-- Platform admin shop view: shop user access actions.
--
-- Platform admins (role su) can make an artist a shop admin, remove a shop
-- admin, and deactivate or reactivate a shop user from the shop detail page.
--
-- Writes go through this SECURITY DEFINER function so the last-admin guard
-- always runs. No update policy is added for platform admins on public.users.
-- The shop org-admin update policy no longer applies to platform admins, so a
-- platform admin who also has an org_id cannot skip the guard through a direct
-- REST update.
--
-- Rules:
-- 1. Only platform admins can call this function.
-- 2. The target must be a shop user (org_id is not null).
-- 3. The target cannot be a platform admin (role su).
-- 4. The new role must be 'admin' or 'artist'.
-- 5. The org user rows are locked while the admin count is checked, so two
--    platform admins cannot remove the last two shop admins at the same time.
-- 6. Removing the last active shop admin is blocked. A user is an active shop
--    admin when is_deleted is false and role is 'admin' or 'owner'.

CREATE OR REPLACE FUNCTION public.platform_update_shop_user(
  p_user_id uuid,
  p_role text,
  p_is_deleted boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  target_org text;
  target_role text;
  target_deleted boolean;
  new_role text := lower(btrim(coalesce(p_role, '')));
  new_deleted boolean := coalesce(p_is_deleted, false);
  other_admins integer := 0;
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  IF new_role NOT IN ('admin', 'artist') THEN
    RAISE EXCEPTION 'Role must be admin or artist.'
      USING ERRCODE = '22023';
  END IF;

  SELECT org_id, lower(role), is_deleted
  INTO target_org, target_role, target_deleted
  FROM public.users
  WHERE id = p_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User not found.' USING ERRCODE = 'P0002';
  END IF;

  IF target_org IS NULL OR btrim(target_org) = '' THEN
    RAISE EXCEPTION 'This user is not in a shop.' USING ERRCODE = '22023';
  END IF;

  -- Lock every user row in the shop before the admin count check.
  PERFORM 1
  FROM public.users
  WHERE org_id = target_org
  ORDER BY id
  FOR UPDATE;

  -- Read the target again after the lock so the guard uses current values.
  SELECT lower(role), is_deleted
  INTO target_role, target_deleted
  FROM public.users
  WHERE id = p_user_id
  FOR UPDATE;

  IF target_role = 'su' THEN
    RAISE EXCEPTION 'Platform admin profiles cannot be changed here.'
      USING ERRCODE = '42501';
  END IF;

  IF target_role NOT IN ('admin', 'owner', 'artist') THEN
    RAISE EXCEPTION 'This user role cannot be changed here.'
      USING ERRCODE = '22023';
  END IF;

  IF target_deleted = false
    AND target_role IN ('admin', 'owner')
    AND NOT (new_deleted = false AND new_role IN ('admin', 'owner'))
  THEN
    SELECT count(*)
    INTO other_admins
    FROM public.users
    WHERE org_id = target_org
      AND id <> p_user_id
      AND is_deleted = false
      AND lower(role) IN ('admin', 'owner');

    IF other_admins = 0 THEN
      RAISE EXCEPTION 'Cannot remove the last active shop admin. Make another user a shop admin first.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.users
  SET role = new_role,
      is_deleted = new_deleted,
      updated_at = now()
  WHERE id = p_user_id;

  RETURN jsonb_build_object(
    'id', p_user_id,
    'org_id', target_org,
    'role', new_role,
    'is_deleted', new_deleted
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_update_shop_user(uuid, text, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.platform_update_shop_user(uuid, text, boolean) FROM anon;
GRANT EXECUTE ON FUNCTION public.platform_update_shop_user(uuid, text, boolean) TO authenticated;

-- Shop org admins keep their update policy for their own shop, except platform
-- admins. A platform admin must use platform_update_shop_user, so the
-- last-admin guard also applies when the platform admin has an org_id.

DROP POLICY IF EXISTS "users_update_by_org_admin" ON public.users;
CREATE POLICY "users_update_by_org_admin"
ON public.users
FOR UPDATE
TO authenticated
USING (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND NOT public.is_platform_admin()
  AND lower(role) <> 'su'
)
WITH CHECK (
  org_id = public.current_org_id()
  AND public.is_org_admin()
  AND NOT public.is_platform_admin()
  AND lower(role) <> 'su'
);
