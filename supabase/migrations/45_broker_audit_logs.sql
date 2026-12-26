-- Migration 45: Append-only durable audit storage for the V-12 Cloudflare Worker
-- R2 capability broker (`public.broker_audit_logs`).
--
-- Compatibility baseline: docs/stage-b2-56-v12-audit-writer-contract.md
--   * Deterministic `event_id` primary key enforces database-level uniqueness.
--   * `payload_hash` (SHA-256 hex of fixed-key canonical JSON) detects
--     conflicting duplicate payloads without overwriting existing rows.
--   * `commit_id` (UUID) and `persisted_at` (server timestamptz) provide explicit
--     durable commit acknowledgement fields required by HttpDurableAuditSink.
--   * `organization_id` allows the broker's 'unknown' / 'invalid' sentinels for
--     pre-authentication rejections (therefore intentionally no FK to
--     public.organizations).
--   * Append-only: UPDATE, DELETE, and TRUNCATE are blocked by trigger AND by
--     omitted grants (even for service_role).
--   * RLS enabled and forced; zero policies for PUBLIC, anon, or authenticated.
--   * Not added to supabase_realtime.
--   * Do NOT apply to hosted Supabase without separate operator authorization.

CREATE TABLE IF NOT EXISTS public.broker_audit_logs (
  event_id text PRIMARY KEY,
  commit_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
  request_id text NOT NULL,
  event_timestamp timestamptz NOT NULL,
  event_timestamp_raw text NOT NULL,
  caller_service text NOT NULL,
  organization_id text NOT NULL,
  storage_class text NOT NULL,
  operation text NOT NULL,
  phase text NOT NULL,
  status integer NOT NULL,
  code text NOT NULL,
  payload_hash text NOT NULL,
  schema_version integer NOT NULL DEFAULT 1,
  retention_class text NOT NULL DEFAULT 'standard',
  legal_hold boolean NOT NULL DEFAULT false,
  persisted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT broker_audit_logs_event_id_check
    CHECK (event_id ~ '^[A-Za-z0-9._:-]{1,128}$'),
  CONSTRAINT broker_audit_logs_request_id_check
    CHECK (request_id ~ '^[A-Za-z0-9._:-]{1,96}$'),
  CONSTRAINT broker_audit_logs_timestamp_raw_len_check
    CHECK (char_length(event_timestamp_raw) BETWEEN 1 AND 40),
  CONSTRAINT broker_audit_logs_caller_service_check
    CHECK (caller_service ~ '^[A-Za-z0-9._:-]{1,64}$'),
  CONSTRAINT broker_audit_logs_org_id_check
    CHECK (organization_id ~ '^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,63}|unknown|invalid)$'),
  CONSTRAINT broker_audit_logs_storage_class_check
    CHECK (storage_class ~ '^[A-Za-z0-9._:-]{1,64}$'),
  CONSTRAINT broker_audit_logs_operation_check
    CHECK (operation ~ '^[A-Za-z0-9._:-]{1,64}$'),
  CONSTRAINT broker_audit_logs_phase_check
    CHECK (phase IN ('prepared', 'completed', 'failed', 'denied')),
  CONSTRAINT broker_audit_logs_status_check
    CHECK (status >= 0 AND status <= 599),
  CONSTRAINT broker_audit_logs_code_check
    CHECK (code ~ '^[A-Za-z0-9._:-]{1,64}$'),
  CONSTRAINT broker_audit_logs_payload_hash_check
    CHECK (payload_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT broker_audit_logs_schema_version_check
    CHECK (schema_version = 1),
  CONSTRAINT broker_audit_logs_retention_class_check
    CHECK (retention_class IN ('standard', 'id_scan_compliance', 'legal_hold'))
);

CREATE INDEX IF NOT EXISTS broker_audit_logs_org_persisted_idx
  ON public.broker_audit_logs (organization_id, persisted_at DESC);

CREATE INDEX IF NOT EXISTS broker_audit_logs_request_idx
  ON public.broker_audit_logs (request_id, persisted_at ASC);

CREATE INDEX IF NOT EXISTS broker_audit_logs_retention_idx
  ON public.broker_audit_logs (retention_class, persisted_at ASC);

-- ---------------------------------------------------------------------------
-- Append-only enforcement (blocks UPDATE, DELETE, and TRUNCATE)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.guard_broker_audit_logs_append_only()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  RAISE EXCEPTION 'broker_audit_logs is append-only; UPDATE, DELETE, and TRUNCATE are forbidden.'
    USING ERRCODE = '42501';
END;
$$;

REVOKE ALL ON FUNCTION public.guard_broker_audit_logs_append_only() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS broker_audit_logs_no_update ON public.broker_audit_logs;
CREATE TRIGGER broker_audit_logs_no_update
  BEFORE UPDATE ON public.broker_audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_broker_audit_logs_append_only();

DROP TRIGGER IF EXISTS broker_audit_logs_no_delete ON public.broker_audit_logs;
CREATE TRIGGER broker_audit_logs_no_delete
  BEFORE DELETE ON public.broker_audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_broker_audit_logs_append_only();

DROP TRIGGER IF EXISTS broker_audit_logs_no_truncate ON public.broker_audit_logs;
CREATE TRIGGER broker_audit_logs_no_truncate
  BEFORE TRUNCATE ON public.broker_audit_logs
  FOR EACH STATEMENT
  EXECUTE FUNCTION public.guard_broker_audit_logs_append_only();

-- ---------------------------------------------------------------------------
-- RLS & least-privilege table grants
-- ---------------------------------------------------------------------------

ALTER TABLE public.broker_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.broker_audit_logs FORCE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.broker_audit_logs FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT ON TABLE public.broker_audit_logs TO service_role;

-- ---------------------------------------------------------------------------
-- Atomic, idempotent, conflict-detecting writer RPC (service_role only)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_broker_audit_event(
  p_event_id text,
  p_request_id text,
  p_event_timestamp text,
  p_caller_service text,
  p_organization_id text,
  p_storage_class text,
  p_operation text,
  p_phase text,
  p_status integer,
  p_code text,
  p_payload_hash text,
  p_schema_version integer DEFAULT 1
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_event_ts timestamptz;
  v_retention text;
  v_commit_id uuid;
  v_persisted_at timestamptz;
  v_existing RECORD;
BEGIN
  IF p_schema_version IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'invalid_schema_version' USING ERRCODE = '22023';
  END IF;
  IF p_event_id IS NULL OR p_event_id !~ '^[A-Za-z0-9._:-]{1,128}$' THEN
    RAISE EXCEPTION 'invalid_event_id' USING ERRCODE = '22023';
  END IF;
  IF p_request_id IS NULL OR p_request_id !~ '^[A-Za-z0-9._:-]{1,96}$' THEN
    RAISE EXCEPTION 'invalid_request_id' USING ERRCODE = '22023';
  END IF;
  IF p_event_timestamp IS NULL OR char_length(btrim(p_event_timestamp)) NOT BETWEEN 1 AND 40 THEN
    RAISE EXCEPTION 'invalid_timestamp' USING ERRCODE = '22023';
  END IF;
  BEGIN
    v_event_ts := btrim(p_event_timestamp)::timestamptz;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'invalid_timestamp' USING ERRCODE = '22023';
  END;
  IF p_caller_service IS NULL OR p_caller_service !~ '^[A-Za-z0-9._:-]{1,64}$' THEN
    RAISE EXCEPTION 'invalid_caller_service' USING ERRCODE = '22023';
  END IF;
  IF p_organization_id IS NULL OR p_organization_id !~ '^(?:[A-Za-z0-9][A-Za-z0-9_-]{0,63}|unknown|invalid)$' THEN
    RAISE EXCEPTION 'invalid_organization_id' USING ERRCODE = '22023';
  END IF;
  IF p_storage_class IS NULL OR p_storage_class !~ '^[A-Za-z0-9._:-]{1,64}$' THEN
    RAISE EXCEPTION 'invalid_storage_class' USING ERRCODE = '22023';
  END IF;
  IF p_operation IS NULL OR p_operation !~ '^[A-Za-z0-9._:-]{1,64}$' THEN
    RAISE EXCEPTION 'invalid_operation' USING ERRCODE = '22023';
  END IF;
  IF p_phase IS NULL OR p_phase NOT IN ('prepared', 'completed', 'failed', 'denied') THEN
    RAISE EXCEPTION 'invalid_phase' USING ERRCODE = '22023';
  END IF;
  IF p_status IS NULL OR p_status < 0 OR p_status > 599 THEN
    RAISE EXCEPTION 'invalid_status' USING ERRCODE = '22023';
  END IF;
  IF p_code IS NULL OR p_code !~ '^[A-Za-z0-9._:-]{1,64}$' THEN
    RAISE EXCEPTION 'invalid_code' USING ERRCODE = '22023';
  END IF;
  IF p_payload_hash IS NULL OR p_payload_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'invalid_payload_hash' USING ERRCODE = '22023';
  END IF;
  -- Ensure event_id correlates deterministically with request_id and phase.
  IF left(p_event_id, char_length(p_request_id) + char_length(p_phase) + 2) <> (p_request_id || ':' || p_phase || ':') THEN
    RAISE EXCEPTION 'invalid_event_id_correlation' USING ERRCODE = '22023';
  END IF;

  v_retention := CASE
    WHEN p_storage_class = 'id_scan' THEN 'id_scan_compliance'
    ELSE 'standard'
  END;

  INSERT INTO public.broker_audit_logs (
    event_id,
    request_id,
    event_timestamp,
    event_timestamp_raw,
    caller_service,
    organization_id,
    storage_class,
    operation,
    phase,
    status,
    code,
    payload_hash,
    schema_version,
    retention_class
  ) VALUES (
    p_event_id,
    p_request_id,
    v_event_ts,
    btrim(p_event_timestamp),
    p_caller_service,
    p_organization_id,
    p_storage_class,
    p_operation,
    p_phase,
    p_status,
    p_code,
    p_payload_hash,
    1,
    v_retention
  )
  ON CONFLICT (event_id) DO NOTHING
  RETURNING commit_id, persisted_at INTO v_commit_id, v_persisted_at;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'status', 'persisted',
      'eventId', p_event_id,
      'payloadHash', p_payload_hash,
      'commitId', v_commit_id::text,
      'persistedAt', to_char(v_persisted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    );
  END IF;

  -- Concurrent duplicate or replay: under READ COMMITTED, Postgres waits for
  -- the conflicting inserter to commit before returning from ON CONFLICT DO
  -- NOTHING, so this SELECT observes the authoritative committed row.
  SELECT payload_hash, commit_id, persisted_at
    INTO v_existing
  FROM public.broker_audit_logs
  WHERE event_id = p_event_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'audit_conflict_resolution_failed' USING ERRCODE = '40001';
  END IF;

  IF v_existing.payload_hash = p_payload_hash THEN
    RETURN jsonb_build_object(
      'status', 'duplicate',
      'eventId', p_event_id,
      'payloadHash', v_existing.payload_hash,
      'commitId', v_existing.commit_id::text,
      'persistedAt', to_char(v_existing.persisted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    );
  END IF;

  -- Conflicting duplicate: never overwrite; return no commitId or persistedAt.
  RETURN jsonb_build_object(
    'status', 'conflict',
    'eventId', p_event_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.record_broker_audit_event(
  text, text, text, text, text, text, text, text, integer, text, text, integer
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.record_broker_audit_event(
  text, text, text, text, text, text, text, text, integer, text, text, integer
) TO service_role;
