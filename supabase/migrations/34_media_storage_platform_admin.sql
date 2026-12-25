-- Platform admin storage management functions.
--
-- Platform admins (role su) can change a shop's storage quota, disable or
-- enable uploads for a shop, and change the active shop limit / default quota
-- for new shops. Every function checks is_platform_admin() and writes an audit
-- record. Ordinary shop users cannot execute these functions.

CREATE OR REPLACE FUNCTION public.platform_set_storage_quota(
  p_org_id text,
  p_quota_bytes bigint
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  actor uuid := auth.uid();
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RAISE EXCEPTION 'Organization is required.' USING ERRCODE = '22023';
  END IF;

  IF p_quota_bytes IS NULL OR p_quota_bytes < 0
    OR p_quota_bytes > 1125899906842624
  THEN
    RAISE EXCEPTION 'Quota must be between 0 and 1 PiB.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization not found.' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.organization_storage_usage
  SET storage_quota_bytes = p_quota_bytes,
      updated_at = now()
  WHERE organization_id = p_org_id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, details
  ) VALUES (
    p_org_id, actor, 'platform_admin', 'quota_updated',
    jsonb_build_object(
      'old_quota_bytes', u.storage_quota_bytes,
      'new_quota_bytes', p_quota_bytes,
      'used_bytes', u.storage_used_bytes,
      'reserved_bytes', u.storage_reserved_bytes
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'organization_id', p_org_id,
    'storage_quota_bytes', p_quota_bytes,
    'storage_used_bytes', u.storage_used_bytes,
    'storage_reserved_bytes', u.storage_reserved_bytes,
    'uploads_disabled', u.uploads_disabled,
    'warning_level', public.storage_warning_level(u.storage_used_bytes, p_quota_bytes)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.platform_set_organization_uploads_disabled(
  p_org_id text,
  p_disabled boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  u public.organization_storage_usage%ROWTYPE;
  actor uuid := auth.uid();
  new_disabled boolean := COALESCE(p_disabled, false);
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RAISE EXCEPTION 'Organization is required.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO u
  FROM public.organization_storage_usage
  WHERE organization_id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization not found.' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.organization_storage_usage
  SET uploads_disabled = new_disabled,
      updated_at = now()
  WHERE organization_id = p_org_id;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, details
  ) VALUES (
    p_org_id, actor, 'platform_admin', 'uploads_toggled',
    jsonb_build_object(
      'old_uploads_disabled', u.uploads_disabled,
      'new_uploads_disabled', new_disabled
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'organization_id', p_org_id,
    'uploads_disabled', new_disabled
  );
END;
$$;

-- Change the platform-wide active shop limit and/or the default storage quota
-- for shops created in the future. Existing shops keep their own quota; use
-- platform_set_storage_quota to change one shop.
CREATE OR REPLACE FUNCTION public.platform_update_platform_settings(
  p_max_active_shops integer DEFAULT NULL,
  p_initial_storage_quota_bytes bigint DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.platform_settings%ROWTYPE;
  actor uuid := auth.uid();
  new_max integer;
  new_initial bigint;
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO s FROM public.platform_settings WHERE id = 1 FOR UPDATE;

  IF NOT FOUND THEN
    INSERT INTO public.platform_settings (id) VALUES (1)
    ON CONFLICT (id) DO NOTHING;
    SELECT * INTO s FROM public.platform_settings WHERE id = 1 FOR UPDATE;
  END IF;

  new_max := COALESCE(p_max_active_shops, s.max_active_shops);
  new_initial := COALESCE(p_initial_storage_quota_bytes, s.initial_storage_quota_bytes);

  IF new_max < 0 OR new_max > 10000 THEN
    RAISE EXCEPTION 'Active shop limit must be between 0 and 10000.' USING ERRCODE = '22023';
  END IF;

  IF new_initial < 0 OR new_initial > 1125899906842624 THEN
    RAISE EXCEPTION 'Initial quota must be between 0 and 1 PiB.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.platform_settings
  SET max_active_shops = new_max,
      initial_storage_quota_bytes = new_initial,
      updated_at = now()
  WHERE id = 1;

  INSERT INTO public.storage_audit_logs (
    organization_id, actor_id, actor_role, action, details
  ) VALUES (
    NULL, actor, 'platform_admin', 'platform_settings_updated',
    jsonb_build_object(
      'old_max_active_shops', s.max_active_shops,
      'new_max_active_shops', new_max,
      'old_initial_storage_quota_bytes', s.initial_storage_quota_bytes,
      'new_initial_storage_quota_bytes', new_initial
    )
  );

  RETURN jsonb_build_object(
    'status', 'ok',
    'max_active_shops', new_max,
    'initial_storage_quota_bytes', new_initial
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_set_storage_quota(text, bigint) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.platform_set_organization_uploads_disabled(text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.platform_update_platform_settings(integer, bigint) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.platform_set_storage_quota(text, bigint) TO authenticated;
GRANT EXECUTE ON FUNCTION public.platform_set_organization_uploads_disabled(text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.platform_update_platform_settings(integer, bigint) TO authenticated;
