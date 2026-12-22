-- Simple server-side rate limiting and duplicate protection for report-crash.
--
-- The public report-crash Edge Function calls store_crash_report with the
-- service role. Each client gets a hashed client key: the signed-in user id
-- when a user token is valid, otherwise the request IP address. Stored keys
-- are hashes, not raw IP addresses. Per client:
--   * the same error message and stack trace is stored once per 10 minutes;
--   * at most 5 new reports are stored per 5 minutes.

ALTER TABLE public.crash_reports
  ADD COLUMN IF NOT EXISTS client_key text,
  ADD COLUMN IF NOT EXISTS dedupe_key text;

CREATE INDEX IF NOT EXISTS crash_reports_client_rate_idx
ON public.crash_reports (client_key, created_at DESC);

CREATE INDEX IF NOT EXISTS crash_reports_dedupe_idx
ON public.crash_reports (client_key, dedupe_key, created_at DESC);

-- Keep the new throttle columns immutable for updates, like the other columns.
CREATE OR REPLACE FUNCTION public.guard_crash_report_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
    OR NEW.created_at IS DISTINCT FROM OLD.created_at
    OR NEW.app_version IS DISTINCT FROM OLD.app_version
    OR NEW.platform IS DISTINCT FROM OLD.platform
    OR NEW.route IS DISTINCT FROM OLD.route
    OR NEW.user_id IS DISTINCT FROM OLD.user_id
    OR NEW.user_email IS DISTINCT FROM OLD.user_email
    OR NEW.error_message IS DISTINCT FROM OLD.error_message
    OR NEW.stack_trace IS DISTINCT FROM OLD.stack_trace
    OR NEW.client_key IS DISTINCT FROM OLD.client_key
    OR NEW.dedupe_key IS DISTINCT FROM OLD.dedupe_key
  THEN
    RAISE EXCEPTION 'Only resolved and resolved_at can change on crash reports.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

-- Stores a crash report unless the client already sent the same report in the
-- last 10 minutes or already stored 5 new reports in the last 5 minutes.
-- Returns jsonb: {status: 'stored'|'duplicate', id: uuid} or
-- {status: 'rate_limited', retry_after_seconds: integer}.
CREATE OR REPLACE FUNCTION public.store_crash_report(
  p_client_key text,
  p_dedupe_key text,
  p_error_message text,
  p_stack_trace text,
  p_app_version text,
  p_platform text,
  p_route text,
  p_user_id uuid,
  p_user_email text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_report_id uuid;
  v_recent_count integer;
  v_retry_after integer;
BEGIN
  -- Serialize calls per client so parallel requests cannot pass together.
  PERFORM pg_advisory_xact_lock(hashtextextended(p_client_key, 0));

  SELECT id INTO v_report_id
  FROM public.crash_reports
  WHERE client_key = p_client_key
    AND dedupe_key = p_dedupe_key
    AND created_at > now() - interval '10 minutes'
  ORDER BY created_at DESC
  LIMIT 1;

  IF v_report_id IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'duplicate', 'id', v_report_id);
  END IF;

  SELECT count(*) INTO v_recent_count
  FROM public.crash_reports
  WHERE client_key = p_client_key
    AND created_at > now() - interval '5 minutes';

  IF v_recent_count >= 5 THEN
    SELECT COALESCE(
      GREATEST(
        1,
        CEIL(EXTRACT(EPOCH FROM (MIN(created_at) + interval '5 minutes' - now())))
      )::integer,
      60
    )
    INTO v_retry_after
    FROM public.crash_reports
    WHERE client_key = p_client_key
      AND created_at > now() - interval '5 minutes';

    RETURN jsonb_build_object(
      'status', 'rate_limited',
      'retry_after_seconds', COALESCE(v_retry_after, 60)
    );
  END IF;

  INSERT INTO public.crash_reports (
    app_version,
    platform,
    route,
    user_id,
    user_email,
    error_message,
    stack_trace,
    client_key,
    dedupe_key
  )
  VALUES (
    p_app_version,
    p_platform,
    p_route,
    p_user_id,
    p_user_email,
    p_error_message,
    p_stack_trace,
    p_client_key,
    p_dedupe_key
  )
  RETURNING id INTO v_report_id;

  RETURN jsonb_build_object('status', 'stored', 'id', v_report_id);
END;
$$;

REVOKE ALL ON FUNCTION public.store_crash_report(text, text, text, text, text, text, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.store_crash_report(text, text, text, text, text, text, text, uuid, text) FROM anon;
REVOKE ALL ON FUNCTION public.store_crash_report(text, text, text, text, text, text, text, uuid, text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.store_crash_report(text, text, text, text, text, text, text, uuid, text) TO service_role;
