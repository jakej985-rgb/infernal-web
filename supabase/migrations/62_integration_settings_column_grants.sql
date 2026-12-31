-- Migration 62: Restore column-level SELECT grants for authenticated on the
-- non-secret public.integration_settings columns added by Migrations 59 and 61.
--
-- Legacy production databases still carry the deprecated `smtp_password` column
-- and enforce column-level SELECT grants for `authenticated` so credentials can
-- never be read from client queries. Migrations 59 and 61 added
-- `google_calendar_name`, `google_contact_group_name`, and
-- `google_email_enabled` without granting SELECT on them, causing HTTP 403 /
-- 42501 on `/settings/integrations`.
--
-- This migration is safe and idempotent on both:
--   * Column-level grant environments (prod): exposes only the 13 non-secret
--     columns listed in `kIntegrationSettingsPublicColumns` while keeping
--     `smtp_password` inaccessible.
--   * Table-level grant environments (staging / fresh CI): redundant column
--     grants are a no-op with zero privilege widening.

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.integration_settings') IS NULL THEN
    RETURN;
  END IF;

  REVOKE ALL ON TABLE public.integration_settings FROM PUBLIC, anon;

  GRANT SELECT (
    org_id,
    type,
    google_connected,
    google_email,
    google_scopes,
    google_email_enabled,
    google_calendar_name,
    google_contact_group_name,
    smtp_connected,
    smtp_host,
    smtp_port,
    smtp_user,
    updated_at
  ) ON TABLE public.integration_settings TO authenticated;
END;
$$;

COMMIT;
