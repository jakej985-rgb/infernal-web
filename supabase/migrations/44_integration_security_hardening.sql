-- Migration 44: Integration security hardening.
--
-- Forward-only, idempotent migration addressing Stage B2 security review findings:
--   1. One-time server-side OAuth state nonce storage & atomic consumption
--      (`public.oauth_state_nonces`, `issue_oauth_state_nonce`, `consume_oauth_state_nonce`).
--   2. Authoritative DELETE webhook provenance recorded inside Postgres triggers
--      (`public.integration_delete_events`, `consume_integration_delete_event`,
--      updated `on_appointment_changes` & `on_client_changes`).
--   3. Durable concurrency-safe outbound email delivery claims
--      (`public.email_delivery_claims`, `claim_email_delivery`, `complete_email_delivery`).
--   4. Atomic transactional integration updates that clear stale peer credentials
--      (`set_shop_smtp_integration`, `set_shop_google_integration`).
--   5. Webhook secret minimum strength aligned to >= 32 UTF-8 bytes
--      (`public.integration_webhook_secret()`).
--
-- All new tables enable RLS and revoke all privileges from PUBLIC, anon, and
-- authenticated. None are added to supabase_realtime. All new RPCs are
-- SECURITY DEFINER with search_path = public, pg_temp and service_role-only.
-- Do NOT apply to hosted Supabase without separate operator authorization.

-- ---------------------------------------------------------------------------
-- 1. One-time OAuth state nonces (stores SHA-256 hash only; zero tokens/secrets)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.oauth_state_nonces (
  nonce_hash text PRIMARY KEY,
  org_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  consumed_at timestamptz,
  CONSTRAINT oauth_state_nonces_hash_hex_check
    CHECK (nonce_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT oauth_state_nonces_org_id_nonempty_check
    CHECK (btrim(org_id) <> ''),
  CONSTRAINT oauth_state_nonces_expiry_order_check
    CHECK (expires_at > created_at)
);

CREATE INDEX IF NOT EXISTS oauth_state_nonces_expires_at_idx
  ON public.oauth_state_nonces (expires_at);

ALTER TABLE public.oauth_state_nonces ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.oauth_state_nonces FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.oauth_state_nonces TO service_role;

CREATE OR REPLACE FUNCTION public.issue_oauth_state_nonce(
  p_nonce_hash text,
  p_org_id text,
  p_user_id uuid,
  p_expires_at timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_profile public.users%ROWTYPE;
BEGIN
  -- Opportunistic bounded cleanup of long-expired nonces.
  DELETE FROM public.oauth_state_nonces
  WHERE expires_at <= v_now - interval '1 hour';

  IF p_nonce_hash IS NULL OR p_nonce_hash !~ '^[0-9a-f]{64}$' THEN
    RETURN jsonb_build_object('status', 'invalid_nonce');
  END IF;
  IF p_org_id IS NULL OR btrim(p_org_id) = '' OR p_user_id IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_binding');
  END IF;
  IF p_expires_at IS NULL OR p_expires_at <= v_now OR p_expires_at > v_now + interval '15 minutes' THEN
    RETURN jsonb_build_object('status', 'invalid_expiry');
  END IF;

  SELECT * INTO v_profile
  FROM public.users
  WHERE id = p_user_id;

  IF NOT FOUND
    OR v_profile.is_deleted = true
    OR v_profile.org_id IS DISTINCT FROM p_org_id
    OR lower(btrim(COALESCE(v_profile.role, ''))) <> 'admin'
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  INSERT INTO public.oauth_state_nonces (nonce_hash, org_id, user_id, expires_at, created_at)
  VALUES (p_nonce_hash, p_org_id, p_user_id, p_expires_at, v_now);

  RETURN jsonb_build_object('status', 'ok');
EXCEPTION
  WHEN unique_violation THEN
    RETURN jsonb_build_object('status', 'duplicate_nonce');
END;
$$;

REVOKE ALL ON FUNCTION public.issue_oauth_state_nonce(text, text, uuid, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.issue_oauth_state_nonce(text, text, uuid, timestamptz) TO service_role;

CREATE OR REPLACE FUNCTION public.consume_oauth_state_nonce(
  p_nonce_hash text,
  p_org_id text,
  p_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_consumed text;
BEGIN
  -- Opportunistic cleanup of long-expired nonces.
  DELETE FROM public.oauth_state_nonces
  WHERE expires_at <= v_now - interval '1 hour';

  IF p_nonce_hash IS NULL OR p_nonce_hash !~ '^[0-9a-f]{64}$'
     OR p_org_id IS NULL OR btrim(p_org_id) = ''
     OR p_user_id IS NULL
  THEN
    RETURN jsonb_build_object('status', 'invalid_or_replayed');
  END IF;

  -- Single atomic UPDATE ensures exactly one concurrent callback succeeds.
  -- Consuming before token exchange prevents a failed callback from making a
  -- state reusable.
  UPDATE public.oauth_state_nonces
  SET consumed_at = v_now
  WHERE nonce_hash = p_nonce_hash
    AND org_id = p_org_id
    AND user_id = p_user_id
    AND consumed_at IS NULL
    AND expires_at > v_now
  RETURNING nonce_hash INTO v_consumed;

  IF v_consumed IS NULL THEN
    RETURN jsonb_build_object('status', 'invalid_or_replayed');
  END IF;

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.consume_oauth_state_nonce(text, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_oauth_state_nonce(text, text, uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 2. Authoritative DELETE webhook provenance
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.integration_delete_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text NOT NULL,
  entity_table text NOT NULL,
  entity_id uuid NOT NULL,
  google_resource_id text NOT NULL,
  deleted_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT (now() + interval '24 hours'),
  consumed_at timestamptz,
  CONSTRAINT integration_delete_events_org_nonempty_check
    CHECK (btrim(org_id) <> ''),
  CONSTRAINT integration_delete_events_table_check
    CHECK (entity_table IN ('appointments', 'clients')),
  CONSTRAINT integration_delete_events_resource_nonempty_check
    CHECK (btrim(google_resource_id) <> '')
);

CREATE INDEX IF NOT EXISTS integration_delete_events_expires_at_idx
  ON public.integration_delete_events (expires_at);

CREATE INDEX IF NOT EXISTS integration_delete_events_lookup_idx
  ON public.integration_delete_events (entity_table, entity_id, org_id)
  WHERE consumed_at IS NULL;

ALTER TABLE public.integration_delete_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.integration_delete_events FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.integration_delete_events TO service_role;

CREATE OR REPLACE FUNCTION public.consume_integration_delete_event(
  p_delete_event_id uuid,
  p_entity_table text,
  p_entity_id uuid,
  p_org_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_resource_id text;
BEGIN
  DELETE FROM public.integration_delete_events
  WHERE expires_at <= v_now;

  IF p_delete_event_id IS NULL
     OR p_entity_table NOT IN ('appointments', 'clients')
     OR p_entity_id IS NULL
     OR p_org_id IS NULL
     OR btrim(p_org_id) = ''
  THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  UPDATE public.integration_delete_events
  SET consumed_at = v_now
  WHERE id = p_delete_event_id
    AND entity_table = p_entity_table
    AND entity_id = p_entity_id
    AND org_id = p_org_id
    AND consumed_at IS NULL
    AND expires_at > v_now
  RETURNING google_resource_id INTO v_resource_id;

  IF v_resource_id IS NULL THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  RETURN jsonb_build_object(
    'status', 'ok',
    'google_resource_id', v_resource_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.consume_integration_delete_event(uuid, text, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_integration_delete_event(uuid, text, uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 3. Outbound email delivery claims (idempotency & crash safety)
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.email_delivery_claims (
  comm_id uuid PRIMARY KEY REFERENCES public.communications(id) ON DELETE CASCADE,
  org_id text NOT NULL,
  claim_token uuid NOT NULL,
  status text NOT NULL,
  claimed_at timestamptz NOT NULL DEFAULT now(),
  lease_expires_at timestamptz NOT NULL,
  completed_at timestamptz,
  error_code text,
  CONSTRAINT email_delivery_claims_org_nonempty_check
    CHECK (btrim(org_id) <> ''),
  CONSTRAINT email_delivery_claims_status_check
    CHECK (status IN ('CLAIMED', 'SENT', 'FAILED', 'UNCERTAIN')),
  CONSTRAINT email_delivery_claims_lease_order_check
    CHECK (lease_expires_at > claimed_at)
);

CREATE INDEX IF NOT EXISTS email_delivery_claims_org_status_idx
  ON public.email_delivery_claims (org_id, status);

ALTER TABLE public.email_delivery_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.email_delivery_claims FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.email_delivery_claims TO service_role;

CREATE OR REPLACE FUNCTION public.claim_email_delivery(
  p_comm_id uuid,
  p_org_id text,
  p_lease_seconds integer DEFAULT 120
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_lease_secs integer := GREATEST(15, LEAST(600, COALESCE(p_lease_seconds, 120)));
  v_comm public.communications%ROWTYPE;
  v_claim public.email_delivery_claims%ROWTYPE;
  v_new_token uuid;
BEGIN
  IF p_comm_id IS NULL OR p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  -- Lock authoritative communication row scoped strictly to org_id.
  SELECT * INTO v_comm
  FROM public.communications
  WHERE id = p_comm_id
    AND org_id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  -- Check existing claim row first so duplicate/abandoned attempts report
  -- accurate claim status rather than blindly retrying.
  SELECT * INTO v_claim
  FROM public.email_delivery_claims
  WHERE comm_id = p_comm_id
  FOR UPDATE;

  IF FOUND THEN
    IF v_claim.org_id IS DISTINCT FROM p_org_id THEN
      RETURN jsonb_build_object('status', 'not_found');
    END IF;

    IF v_claim.status IN ('SENT', 'FAILED', 'UNCERTAIN') THEN
      RETURN jsonb_build_object(
        'status', 'already_handled',
        'claim_status', v_claim.status
      );
    END IF;

    IF v_claim.lease_expires_at > v_now THEN
      RETURN jsonb_build_object(
        'status', 'already_claimed',
        'claim_status', 'CLAIMED'
      );
    END IF;

    -- Lease expired/abandoned: do NOT auto-resend because the prior worker may
    -- already have handed the message to SMTP/Gmail. Transition to UNCERTAIN
    -- for explicit operator reconciliation.
    UPDATE public.email_delivery_claims
    SET status = 'UNCERTAIN',
        error_code = 'claim_expired',
        completed_at = v_now
    WHERE comm_id = p_comm_id;

    UPDATE public.communications
    SET status = 'FAILED',
        sent_at = v_now,
        updated_at = v_now
    WHERE id = p_comm_id
      AND org_id = p_org_id
      AND status = 'PENDING';

    RETURN jsonb_build_object(
      'status', 'uncertain',
      'claim_status', 'UNCERTAIN'
    );
  END IF;

  IF v_comm.type <> 'Email'
     OR v_comm.direction <> 'OUTBOUND'
     OR v_comm.status <> 'PENDING'
  THEN
    RETURN jsonb_build_object(
      'status', 'not_pending',
      'comm_status', v_comm.status
    );
  END IF;

  v_new_token := gen_random_uuid();
  INSERT INTO public.email_delivery_claims (
    comm_id, org_id, claim_token, status, claimed_at, lease_expires_at
  ) VALUES (
    p_comm_id,
    p_org_id,
    v_new_token,
    'CLAIMED',
    v_now,
    v_now + make_interval(secs => v_lease_secs)
  );

  RETURN jsonb_build_object(
    'status', 'claimed',
    'claim_token', v_new_token,
    'comm', jsonb_build_object(
      'id', v_comm.id,
      'org_id', v_comm.org_id,
      'client_id', v_comm.client_id,
      'content', v_comm.content
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.claim_email_delivery(uuid, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_email_delivery(uuid, text, integer) TO service_role;

CREATE OR REPLACE FUNCTION public.complete_email_delivery(
  p_comm_id uuid,
  p_org_id text,
  p_claim_token uuid,
  p_outcome text,
  p_error_code text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_outcome text := upper(btrim(COALESCE(p_outcome, '')));
  v_claim public.email_delivery_claims%ROWTYPE;
BEGIN
  IF p_comm_id IS NULL OR p_org_id IS NULL OR p_claim_token IS NULL THEN
    RETURN jsonb_build_object('status', 'claim_mismatch');
  END IF;
  IF v_outcome NOT IN ('SENT', 'FAILED', 'UNCERTAIN') THEN
    RETURN jsonb_build_object('status', 'invalid_outcome');
  END IF;

  UPDATE public.email_delivery_claims
  SET status = v_outcome,
      error_code = CASE
        WHEN v_outcome = 'SENT' THEN NULL
        ELSE left(COALESCE(NULLIF(btrim(p_error_code), ''), lower(v_outcome)), 64)
      END,
      completed_at = v_now
  WHERE comm_id = p_comm_id
    AND org_id = p_org_id
    AND claim_token = p_claim_token
    AND status = 'CLAIMED'
  RETURNING * INTO v_claim;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'claim_mismatch');
  END IF;

  -- Preserve communications.status values expected by Flutter (PENDING/SENT/FAILED).
  -- Exact UNCERTAIN distinction lives in email_delivery_claims.status.
  UPDATE public.communications
  SET status = CASE WHEN v_outcome = 'SENT' THEN 'SENT' ELSE 'FAILED' END,
      sent_at = v_now,
      updated_at = v_now
  WHERE id = p_comm_id
    AND org_id = p_org_id;

  RETURN jsonb_build_object('status', 'ok', 'claim_status', v_outcome);
END;
$$;

REVOKE ALL ON FUNCTION public.complete_email_delivery(uuid, text, uuid, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_email_delivery(uuid, text, uuid, text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 4. Transactional SMTP & Google integration configuration RPCs
-- ---------------------------------------------------------------------------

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
    updated_at
  ) VALUES (
    p_org_id,
    p_encrypted_password,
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

  INSERT INTO public.integration_secrets (
    org_id,
    google_access_token,
    google_refresh_token,
    google_expiry_date,
    smtp_password,
    updated_at
  ) VALUES (
    p_org_id,
    p_access_token,
    NULLIF(btrim(COALESCE(p_refresh_token, '')), ''),
    p_expiry_date,
    NULL,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    google_access_token = EXCLUDED.google_access_token,
    google_refresh_token = COALESCE(
      NULLIF(btrim(COALESCE(EXCLUDED.google_refresh_token, '')), ''),
      public.integration_secrets.google_refresh_token
    ),
    google_expiry_date = EXCLUDED.google_expiry_date,
    smtp_password = NULL,
    updated_at = v_now;

  INSERT INTO public.integration_settings (
    org_id,
    type,
    google_connected,
    google_email,
    google_scopes,
    smtp_connected,
    smtp_host,
    smtp_port,
    smtp_user,
    updated_at
  ) VALUES (
    p_org_id,
    'google',
    true,
    NULLIF(btrim(COALESCE(p_google_email, '')), ''),
    COALESCE(p_google_scopes, ARRAY[]::text[]),
    false,
    NULL,
    587,
    NULL,
    v_now
  )
  ON CONFLICT (org_id) DO UPDATE SET
    type = 'google',
    google_connected = true,
    google_email = EXCLUDED.google_email,
    google_scopes = EXCLUDED.google_scopes,
    smtp_connected = false,
    smtp_host = NULL,
    smtp_port = 587,
    smtp_user = NULL,
    updated_at = v_now;

  RETURN jsonb_build_object('status', 'ok');
END;
$$;

REVOKE ALL ON FUNCTION public.set_shop_google_integration(text, text, text[], text, text, bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_shop_google_integration(text, text, text[], text, text, bigint) TO service_role;

-- ---------------------------------------------------------------------------
-- 5. Align webhook secret minimum strength to >= 32 UTF-8 bytes
-- ---------------------------------------------------------------------------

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

  -- Enforce >= 32 UTF-8 bytes consistently with Edge Function verifyWebhookRequest().
  IF secret_val IS NULL OR octet_length(secret_val) < 32 THEN
    RETURN NULL;
  END IF;
  RETURN secret_val;
END;
$$;

REVOKE ALL ON FUNCTION public.integration_webhook_secret() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.integration_webhook_secret() FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.integration_webhook_secret() TO service_role;

-- ---------------------------------------------------------------------------
-- 6. Update appointment & client webhook triggers to record authoritative
--    DELETE provenance before enqueueing pg_net requests
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.on_appointment_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  base_url text := public.function_base_url();
  webhook_secret text := public.integration_webhook_secret();
  v_delete_event_id uuid;
  v_body jsonb;
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped sync-appointment webhook: no current project function URL is available';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF webhook_secret IS NULL THEN
    RAISE WARNING 'Skipped sync-appointment webhook: integration_webhook_secret is not configured';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  v_body := jsonb_build_object(
    'type', TG_OP,
    'table', TG_TABLE_NAME,
    'schema', TG_TABLE_SCHEMA,
    'record', CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END,
    'old_record', CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE NULL END
  );

  IF TG_OP = 'DELETE'
     AND NULLIF(btrim(COALESCE(OLD.google_event_id, '')), '') IS NOT NULL
  THEN
    INSERT INTO public.integration_delete_events (
      org_id, entity_table, entity_id, google_resource_id
    ) VALUES (
      OLD.org_id, 'appointments', OLD.id, btrim(OLD.google_event_id)
    )
    RETURNING id INTO v_delete_event_id;

    v_body := v_body || jsonb_build_object('delete_event_id', v_delete_event_id);
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/sync-appointment',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', webhook_secret
    ),
    body := v_body
  );
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

REVOKE ALL ON FUNCTION public.on_appointment_changes() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.on_client_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  base_url text := public.function_base_url();
  webhook_secret text := public.integration_webhook_secret();
  v_delete_event_id uuid;
  v_body jsonb;
BEGIN
  IF base_url IS NULL THEN
    RAISE WARNING 'Skipped sync-contact webhook: no current project function URL is available';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF webhook_secret IS NULL THEN
    RAISE WARNING 'Skipped sync-contact webhook: integration_webhook_secret is not configured';
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  v_body := jsonb_build_object(
    'type', TG_OP,
    'table', TG_TABLE_NAME,
    'schema', TG_TABLE_SCHEMA,
    'record', CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END,
    'old_record', CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE NULL END
  );

  IF TG_OP = 'DELETE'
     AND NULLIF(btrim(COALESCE(OLD.google_contact_resource_name, '')), '') IS NOT NULL
  THEN
    INSERT INTO public.integration_delete_events (
      org_id, entity_table, entity_id, google_resource_id
    ) VALUES (
      OLD.org_id, 'clients', OLD.id, btrim(OLD.google_contact_resource_name)
    )
    RETURNING id INTO v_delete_event_id;

    v_body := v_body || jsonb_build_object('delete_event_id', v_delete_event_id);
  END IF;

  PERFORM net.http_post(
    url := base_url || '/functions/v1/sync-contact',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', webhook_secret
    ),
    body := v_body
  );
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;

REVOKE ALL ON FUNCTION public.on_client_changes() FROM PUBLIC, anon, authenticated;
