-- Platform admin shop view: read shop users.
--
-- Platform admins (role su) can read users in any shop so the platform admin
-- Shops page can list shop staff and show a warning when a shop has no active
-- shop admin.
--
-- This adds a read policy only. Platform admins still cannot create, edit or
-- delete shop users through RLS. Other roles keep the org-scoped access from
-- migration 13, so shop admins and artists still only touch their own shop.

DROP POLICY IF EXISTS "platform_admins_select_shop_users" ON public.users;
CREATE POLICY "platform_admins_select_shop_users"
ON public.users
FOR SELECT
TO authenticated
USING (public.is_platform_admin());
