-- Integration webhook authentication and trigger search_path hardening.
--
-- Replaces the unauthenticated pg_net webhook triggers introduced in migrations
-- 12 and 23 so outbound calls to send-email, sync-appointment, and sync-contact
-- MUST attach a shared secret header (`x-webhook-secret`).
--
-- Secret lookup order (fails closed when unset — skips HTTP + RAISE WARNING):
--   1. Supabase Vault: vault.decrypted_secrets WHERE name = 'integration_webhook_secret'
--      (checked safely with to_regclass so local Postgres without Vault still migrates).
--   2. Database setting: app.settings.integration_webhook_secret
--
-- Edge Functions require matching INTERNAL_WEBHOOK_SECRET (min 16 chars) and
-- return 503 if unset or 401 if missing/mismatched.

CREATE OR REPLACE FUNCTION public.function_base_url()
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  configured_url text;
  local_env text;
  headers jsonb;
  host text;
  proto text;
BEGIN
  -- A-05: Prefer an explicitly configured trusted functions URL (Vault, then
  -- database setting). Incoming Host headers must never redirect
  -- x-webhook-secret to an attacker-controlled host.
  IF to_regclass('vault.decrypted_secrets') IS NOT NULL THEN
    BEGIN
      EXECUTE 'SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = ''functions_base_url'' LIMIT 1'
      INTO configured_url;
    EXCEPTION WHEN OTHERS THEN
      configured_url := NULL;
    END;
  END IF;

  configured_url := nullif(rtrim(btrim(coalesce(configured_url, '')), '/'), '');
  IF configured_url IS NULL THEN
    configured_url := nullif(rtrim(btrim(coalesce(current_setting('app.settings.functions_base_url', true), '')), '/'), '');
  END IF;

  IF configured_url IS NOT NULL THEN
    -- Accept exact HTTPS origin URLs (domain with >=1 dot, optional valid port)
    -- or HTTP loopback origins for explicit local development config.
    -- Invalid configured URLs fail closed (never fall through to request Host).
    IF configured_url ~ '^https://[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+(:(6553[0-5]|655[0-2][0-9]|65[0-4][0-9]{2}|6[0-4][0-9]{3}|[1-5][0-9]{4}|[1-9][0-9]{0,3}))?$'
       OR configured_url ~ '^http://(localhost|127\.0\.0\.1)(:(6553[0-5]|655[0-2][0-9]|65[0-4][0-9]{2}|6[0-4][0-9]{3}|[1-5][0-9]{4}|[1-9][0-9]{0,3}))?$'
    THEN
      RETURN lower(configured_url);
    END IF;
    RETURN NULL;
  END IF;

  -- Request-host fallback is permitted ONLY in an explicitly flagged local
  -- development/test environment and ONLY for loopback hosts.
  local_env := lower(btrim(coalesce(current_setting('app.settings.environment', true), '')));
  IF local_env NOT IN ('local', 'development', 'test') THEN
    RETURN NULL;
  END IF;

  BEGIN
    headers := nullif(current_setting('request.headers', true), '')::jsonb;
  EXCEPTION WHEN OTHERS THEN
    headers := NULL;
  END;

  IF headers IS NOT NULL THEN
    host := lower(btrim(coalesce(headers->>'host', '')));
    IF host ~ '^(localhost|127\.0\.0\.1)(:(6553[0-5]|655[0-2][0-9]|65[0-4][0-9]{2}|6[0-4][0-9]{3}|[1-5][0-9]{4}|[1-9][0-9]{0,3}))?$' THEN
      proto := lower(btrim(coalesce(headers->>'x-forwarded-proto', '')));
      IF proto NOT IN ('http', 'https') THEN
        proto := 'http';
      END IF;
      RETURN proto || '://' || host;
    END IF;
  END IF;

  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.function_base_url() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.function_base_url() FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.function_base_url() TO service_role;

CREATE OR REPLACE FUNCTION public.integration_webhook_secret()
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  secret_val text;
BEGIN
  IF to_regclass('vault.decrypted_secrets') IS NOT NULL THEN
    BEGIN
      EXECUTE 'SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = ''integration_webhook_secret'' LIMIT 1'
      INTO secret_val;
    EXCEPTION WHEN OTHERS THEN
      secret_val := NULL;
    END;
  END IF;

  secret_val := nullif(btrim(coalesce(secret_val, '')), '');
  IF secret_val IS NULL THEN
    secret_val := nullif(btrim(coalesce(current_setting('app.settings.integration_webhook_secret', true), '')), '');
  END IF;

  IF secret_val IS NULL OR length(secret_val) < 16 THEN
    RETURN NULL;
  END IF;
  RETURN secret_val;
END;
$$;

REVOKE ALL ON FUNCTION public.integration_webhook_secret() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.integration_webhook_secret() FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.integration_webhook_secret() TO service_role;

-- 1. Authenticated webhook for Communications -> Email Sending
CREATE OR REPLACE FUNCTION public.on_communication_created()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  base_url text := public.function_base_url();
  webhook_secret text := public.integration_webhook_secret();
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped send-email webhook: no current project function URL is available';
    RETURN NEW;
  END IF;

  IF webhook_secret IS NULL THEN
    RAISE WARNING 'Skipped send-email webhook: integration_webhook_secret is not configured';
    RETURN NEW;
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/send-email',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', webhook_secret
    ),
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

-- 2. Authenticated webhook for Appointments -> Google Calendar Sync
CREATE OR REPLACE FUNCTION public.on_appointment_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  base_url text := public.function_base_url();
  webhook_secret text := public.integration_webhook_secret();
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped sync-appointment webhook: no current project function URL is available';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF webhook_secret IS NULL THEN
    RAISE WARNING 'Skipped sync-appointment webhook: integration_webhook_secret is not configured';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/sync-appointment',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', webhook_secret
    ),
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

-- 3. Authenticated webhook for Clients -> Google Contacts Sync
CREATE OR REPLACE FUNCTION public.on_client_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  base_url text := public.function_base_url();
  webhook_secret text := public.integration_webhook_secret();
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped sync-contact webhook: no current project function URL is available';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF webhook_secret IS NULL THEN
    RAISE WARNING 'Skipped sync-contact webhook: integration_webhook_secret is not configured';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/sync-contact',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', webhook_secret
    ),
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
