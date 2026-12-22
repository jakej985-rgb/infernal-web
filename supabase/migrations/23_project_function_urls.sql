-- Make the database triggers call Edge Functions in the current project.
--
-- Migration 12 hardcoded the production project ref. This migration replaces
-- the three trigger functions with a version that builds the URL from the
-- current PostgREST request host, so the trigger calls the functions in the
-- project that received the write.
--
-- Direct SQL writes have no request host. For those, the triggers use the
-- database setting app.settings.functions_base_url when it is set. If no
-- trusted base URL exists, the trigger skips the HTTP call and logs a warning.
-- It never falls back to another project.

CREATE OR REPLACE FUNCTION public.function_base_url()
RETURNS text
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  headers jsonb;
  host text;
  proto text;
BEGIN
  BEGIN
    headers := nullif(current_setting('request.headers', true), '')::jsonb;
  EXCEPTION WHEN OTHERS THEN
    headers := NULL;
  END;

  IF headers IS NOT NULL THEN
    host := lower(btrim(coalesce(headers->>'host', '')));

    -- Hosted Supabase API host: <project-ref>.supabase.co
    IF host ~ '^[a-z0-9-]+(\.[a-z0-9-]+)*\.supabase\.co$' THEN
      RETURN 'https://' || host;
    END IF;

    -- Local Supabase stack: 127.0.0.1:54321 or localhost:54321
    IF host ~ '^(localhost|127\.0\.0\.1)(:[0-9]+)?$' THEN
      proto := lower(btrim(coalesce(headers->>'x-forwarded-proto', '')));
      IF proto NOT IN ('http', 'https') THEN
        proto := 'http';
      END IF;
      RETURN proto || '://' || host;
    END IF;
  END IF;

  RETURN nullif(rtrim(current_setting('app.settings.functions_base_url', true), '/'), '');
END;
$$;

REVOKE ALL ON FUNCTION public.function_base_url() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.function_base_url() FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.function_base_url() TO service_role;

-- 1. Webhook for Communications -> Email Sending
CREATE OR REPLACE FUNCTION public.on_communication_created()
RETURNS TRIGGER LANGUAGE plpgsql
SECURITY DEFINER AS $$
DECLARE
  base_url text := public.function_base_url();
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped send-email webhook: no current project function URL is available';
    RETURN NEW;
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/send-email',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := jsonb_build_object(
      'type', TG_OP,
      'table', TG_TABLE_NAME,
      'schema', TG_TABLE_SCHEMA,
      'record', to_jsonb(NEW)
    )
  );
  RETURN NEW;
END;
$$;

-- 2. Webhook for Appointments -> Google Calendar Sync
CREATE OR REPLACE FUNCTION public.on_appointment_changes()
RETURNS TRIGGER LANGUAGE plpgsql
SECURITY DEFINER AS $$
DECLARE
  base_url text := public.function_base_url();
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped sync-appointment webhook: no current project function URL is available';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/sync-appointment',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := jsonb_build_object(
      'type', TG_OP,
      'table', TG_TABLE_NAME,
      'schema', TG_TABLE_SCHEMA,
      'record', CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END,
      'old_record', CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE NULL END
    )
  );
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

-- 3. Webhook for Clients -> Google Contacts Sync
CREATE OR REPLACE FUNCTION public.on_client_changes()
RETURNS TRIGGER LANGUAGE plpgsql
SECURITY DEFINER AS $$
DECLARE
  base_url text := public.function_base_url();
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped sync-contact webhook: no current project function URL is available';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/sync-contact',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := jsonb_build_object(
      'type', TG_OP,
      'table', TG_TABLE_NAME,
      'schema', TG_TABLE_SCHEMA,
      'record', CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END,
      'old_record', CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE NULL END
    )
  );
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;
