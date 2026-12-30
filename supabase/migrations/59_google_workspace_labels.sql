-- Migration 59: Dynamic shop labels for Google Calendar & Contacts sync.
--   * Adds integration_secrets.google_contact_group_resource_name to cache the
--     per-shop Google People API contact group (Label) resource name.
--   * Adds non-secret display columns integration_settings.google_calendar_name
--     and integration_settings.google_contact_group_name for UI display.
--   * Updates set_shop_smtp_integration() to clear those columns when switching
--     from Google Workspace to SMTP.

BEGIN;

ALTER TABLE public.integration_secrets
  ADD COLUMN IF NOT EXISTS google_contact_group_resource_name text;

ALTER TABLE public.integration_settings
  ADD COLUMN IF NOT EXISTS google_calendar_name text,
  ADD COLUMN IF NOT EXISTS google_contact_group_name text;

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

  INSERT INTO public.integration_secrets (
    org_id,
    smtp_password,
    google_access_token,
    google_refresh_token,
    google_expiry_date,
    google_calendar_id,
    google_contact_group_resource_name,
    updated_at
  ) VALUES (
    p_org_id,
    p_encrypted_password,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    smtp_password = EXCLUDED.smtp_password,
    google_access_token = NULL,
    google_refresh_token = NULL,
    google_expiry_date = NULL,
    google_calendar_id = NULL,
    google_contact_group_resource_name = NULL,
    updated_at = v_now;

  INSERT INTO public.integration_settings (
    org_id,
    type,
    smtp_connected,
    smtp_host,
    smtp_port,
    smtp_user,
    google_connected,
    google_email,
    google_scopes,
    google_calendar_name,
    google_contact_group_name,
    updated_at
  ) VALUES (
    p_org_id,
    'smtp',
    true,
    btrim(p_smtp_host),
    p_smtp_port,
    btrim(p_smtp_user),
    false,
    NULL,
    NULL,
    NULL,
    NULL,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    type = 'smtp',
    smtp_connected = true,
    smtp_host = EXCLUDED.smtp_host,
    smtp_port = EXCLUDED.smtp_port,
    smtp_user = EXCLUDED.smtp_user,
    google_connected = false,
    google_email = NULL,
    google_scopes = NULL,
    google_calendar_name = NULL,
    google_contact_group_name = NULL,
    updated_at = v_now;

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_smtp_integration(text, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_smtp_integration(text, text, integer, text, text) TO service_role;

COMMIT;
