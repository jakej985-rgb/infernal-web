-- Migration 61: Decouple Google Workspace Calendar/Contacts from outbound email.
--   * Adds integration_settings.google_email_enabled (default true).
--   * Preserves SMTP settings when connecting Google and preserves Google
--     tokens/Calendar/Contacts when saving SMTP.
--   * When connecting Google for the first time (google_connected false -> true):
--       - If SMTP is connected with a NON-Gmail address, default google_email_enabled = false
--         so custom-domain SMTP keeps sending email untouched.
--       - Otherwise (no SMTP, or SMTP user is @gmail.com / @googlemail.com),
--         default google_email_enabled = true.
--   * Adds set_google_email_enabled(p_org_id, p_enabled) for active shop admins.

BEGIN;

ALTER TABLE public.integration_settings
  ADD COLUMN IF NOT EXISTS google_email_enabled boolean NOT NULL DEFAULT true;

UPDATE public.integration_settings
SET google_email_enabled = false
WHERE COALESCE(google_connected, false) = false
  AND COALESCE(smtp_connected, false) = true;

CREATE OR REPLACE FUNCTION public.is_gmail_address(p_email text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT lower(btrim(COALESCE(p_email, ''))) ~ '@(gmail|googlemail)\.com$';
$$;

REVOKE ALL ON FUNCTION public.is_gmail_address(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_gmail_address(text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.set_shop_smtp_integration(
  p_org_id text,
  p_smtp_host text,
  p_smtp_port integer,
  p_smtp_user text,
  p_encrypted_password text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object('status', 'invalid_org');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.organizations WHERE id = p_org_id) THEN
    RETURN jsonb_build_object('status', 'org_not_found');
  END IF;
  IF p_smtp_host IS NULL OR btrim(p_smtp_host) = '' OR length(p_smtp_host) > 253 THEN
    RETURN jsonb_build_object('status', 'invalid_host');
  END IF;
  IF p_smtp_port IS NULL OR p_smtp_port NOT IN (25, 465, 587, 2525) THEN
    RETURN jsonb_build_object('status', 'invalid_port');
  END IF;
  IF p_smtp_user IS NULL OR btrim(p_smtp_user) = '' OR length(p_smtp_user) > 254 THEN
    RETURN jsonb_build_object('status', 'invalid_user');
  END IF;
  IF p_encrypted_password IS NULL OR p_encrypted_password NOT LIKE 'gcm:v1:%' THEN
    RETURN jsonb_build_object('status', 'invalid_secret_format');
  END IF;

  -- Preserve existing Google tokens, Calendar ID, and Contacts Label.
  INSERT INTO public.integration_secrets (
    org_id,
    smtp_password,
    updated_at
  ) VALUES (
    p_org_id,
    p_encrypted_password,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    smtp_password = EXCLUDED.smtp_password,
    updated_at = v_now;

  -- Saving SMTP makes SMTP the active outbound email sender (user can re-check
  -- Gmail anytime while keeping Google Calendar & Contacts connected).
  INSERT INTO public.integration_settings (
    org_id,
    type,
    smtp_connected,
    smtp_host,
    smtp_port,
    smtp_user,
    google_email_enabled,
    updated_at
  ) VALUES (
    p_org_id,
    'smtp',
    true,
    btrim(p_smtp_host),
    p_smtp_port,
    btrim(p_smtp_user),
    false,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    type = 'smtp',
    smtp_connected = true,
    smtp_host = EXCLUDED.smtp_host,
    smtp_port = EXCLUDED.smtp_port,
    smtp_user = EXCLUDED.smtp_user,
    google_email_enabled = false,
    updated_at = v_now;

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_smtp_integration(text, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_smtp_integration(text, text, integer, text, text) TO service_role;

CREATE OR REPLACE FUNCTION public.set_shop_google_integration(
  p_org_id text,
  p_google_email text,
  p_google_scopes text[],
  p_access_token text,
  p_refresh_token text,
  p_expiry_date bigint
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_existing public.integration_settings%ROWTYPE;
  v_email_enabled boolean := true;
  v_next_type text := 'google';
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object('status', 'invalid_org');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.organizations WHERE id = p_org_id) THEN
    RETURN jsonb_build_object('status', 'org_not_found');
  END IF;
  IF p_access_token IS NULL OR btrim(p_access_token) = '' THEN
    RETURN jsonb_build_object('status', 'invalid_access_token');
  END IF;
  IF p_expiry_date IS NULL OR p_expiry_date <= 0 THEN
    RETURN jsonb_build_object('status', 'invalid_expiry');
  END IF;

  SELECT * INTO v_existing
  FROM public.integration_settings
  WHERE org_id = p_org_id
  FOR UPDATE;

  IF FOUND AND COALESCE(v_existing.google_connected, false) = true THEN
    -- Preserve explicit toggle choice on re-auth / token reconnect.
    v_email_enabled := COALESCE(v_existing.google_email_enabled, true);
  ELSIF FOUND
    AND COALESCE(v_existing.smtp_connected, false) = true
    AND NOT public.is_gmail_address(v_existing.smtp_user)
  THEN
    -- Existing non-Gmail SMTP stays active by default.
    v_email_enabled := false;
  ELSE
    -- No SMTP, or SMTP sender is a Gmail address -> default Gmail ON.
    v_email_enabled := true;
  END IF;

  IF v_email_enabled THEN
    v_next_type := 'google';
  ELSIF FOUND AND COALESCE(v_existing.smtp_connected, false) = true THEN
    v_next_type := 'smtp';
  ELSE
    v_next_type := 'google';
  END IF;

  -- Preserve existing smtp_password so both can stay configured side-by-side.
  INSERT INTO public.integration_secrets (
    org_id,
    google_access_token,
    google_refresh_token,
    google_expiry_date,
    updated_at
  ) VALUES (
    p_org_id,
    p_access_token,
    NULLIF(btrim(COALESCE(p_refresh_token, '')), ''),
    p_expiry_date,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    google_access_token = EXCLUDED.google_access_token,
    google_refresh_token = COALESCE(
      NULLIF(btrim(COALESCE(EXCLUDED.google_refresh_token, '')), ''),
      public.integration_secrets.google_refresh_token
    ),
    google_expiry_date = EXCLUDED.google_expiry_date,
    updated_at = v_now;

  INSERT INTO public.integration_settings (
    org_id,
    type,
    google_connected,
    google_email,
    google_scopes,
    google_email_enabled,
    updated_at
  ) VALUES (
    p_org_id,
    v_next_type,
    true,
    NULLIF(btrim(COALESCE(p_google_email, '')), ''),
    COALESCE(p_google_scopes, ARRAY[]::text[]),
    v_email_enabled,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    type = v_next_type,
    google_connected = true,
    google_email = EXCLUDED.google_email,
    google_scopes = EXCLUDED.google_scopes,
    google_email_enabled = v_email_enabled,
    updated_at = v_now;

  RETURN jsonb_build_object(
    'status', 'ok',
    'google_email_enabled', v_email_enabled,
    'active_email_provider', CASE
      WHEN v_email_enabled THEN 'google'
      WHEN FOUND AND COALESCE(v_existing.smtp_connected, false) THEN 'smtp'
      ELSE 'none'
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_google_integration(text, text, text[], text, text, bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_google_integration(text, text, text[], text, text, bigint) TO service_role;

CREATE OR REPLACE FUNCTION public.set_google_email_enabled(
  p_org_id text,
  p_enabled boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
  v_settings public.integration_settings%ROWTYPE;
  v_enabled boolean := COALESCE(p_enabled, false);
  v_next_type text;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR upper(btrim(p_org_id)) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'invalid_org');
  END IF;

  SELECT * INTO v_user FROM public.users WHERE id = v_uid;
  IF NOT FOUND
     OR v_user.is_deleted = true
     OR v_user.org_id IS DISTINCT FROM btrim(p_org_id)
     OR lower(btrim(COALESCE(v_user.role, ''))) NOT IN ('admin', 'owner')
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT * INTO v_org FROM public.organizations WHERE id = btrim(p_org_id);
  IF NOT FOUND OR v_org.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  SELECT * INTO v_settings
  FROM public.integration_settings
  WHERE org_id = btrim(p_org_id)
  FOR UPDATE;

  IF NOT FOUND OR COALESCE(v_settings.google_connected, false) = false THEN
    RETURN jsonb_build_object('status', 'google_not_connected');
  END IF;

  IF v_enabled THEN
    v_next_type := 'google';
  ELSIF COALESCE(v_settings.smtp_connected, false) = true THEN
    v_next_type := 'smtp';
  ELSE
    v_next_type := 'google';
  END IF;

  UPDATE public.integration_settings
  SET google_email_enabled = v_enabled,
      type = v_next_type,
      updated_at = now()
  WHERE org_id = btrim(p_org_id);

  RETURN jsonb_build_object(
    'status', 'ok',
    'google_email_enabled', v_enabled,
    'active_email_provider', CASE
      WHEN v_enabled THEN 'google'
      WHEN COALESCE(v_settings.smtp_connected, false) THEN 'smtp'
      ELSE 'none'
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_google_email_enabled(text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_google_email_enabled(text, boolean) TO authenticated, service_role;

COMMIT;
