-- Platform admin shop management.
--
-- Platform admins (role su) can view and edit existing shops from the Shops
-- page. They need to read and write settings for any shop and update the shop
-- organization record. Other roles keep the org-scoped access from migration
-- 13, so shop admins and artists still only touch their own shop.

-- ---------------------------------------------------------------------------
-- settings: platform admins read, insert and update settings for any shop.
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "platform_admins_select_settings" ON public.settings;
CREATE POLICY "platform_admins_select_settings"
ON public.settings
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admins_insert_settings" ON public.settings;
CREATE POLICY "platform_admins_insert_settings"
ON public.settings
FOR INSERT
TO authenticated
WITH CHECK (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admins_update_settings" ON public.settings;
CREATE POLICY "platform_admins_update_settings"
ON public.settings
FOR UPDATE
TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());

-- ---------------------------------------------------------------------------
-- organizations: platform admins update any shop record. They already have
-- read access from migration 16.
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "platform_admins_update_organizations" ON public.organizations;
CREATE POLICY "platform_admins_update_organizations"
ON public.organizations
FOR UPDATE
TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());
