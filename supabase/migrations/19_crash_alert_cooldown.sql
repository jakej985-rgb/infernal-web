-- Alert cooldown per crash error group.
--
-- The report-crash Edge Function calls claim_crash_alert before it sends a
-- crash alert. The first report for an error group claims the alert. Later
-- reports in the same group cannot send another alert until the cooldown time
-- has passed since the last alert for that group.
--
-- The Edge Function sends a SHA-256 hash of the trimmed error message as the
-- group key. Only the service role can call the function or read the table.

CREATE TABLE IF NOT EXISTS public.crash_alert_state (
  group_key text PRIMARY KEY,
  last_alerted_at timestamptz NOT NULL DEFAULT now()
);

REVOKE ALL ON TABLE public.crash_alert_state FROM anon;
REVOKE ALL ON TABLE public.crash_alert_state FROM authenticated;
GRANT ALL ON TABLE public.crash_alert_state TO service_role;

ALTER TABLE public.crash_alert_state ENABLE ROW LEVEL SECURITY;

-- Returns true when this caller may send an alert for the group now, and
-- records the alert time. Returns false during the cooldown.
CREATE OR REPLACE FUNCTION public.claim_crash_alert(
  p_group_key text,
  p_cooldown_seconds integer
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_now timestamptz := now();
  v_cooldown integer := LEAST(GREATEST(COALESCE(p_cooldown_seconds, 3600), 1), 2592000);
  v_claimed boolean;
BEGIN
  IF p_group_key IS NULL OR length(trim(p_group_key)) = 0 THEN
    RETURN false;
  END IF;

  INSERT INTO public.crash_alert_state (group_key, last_alerted_at)
  VALUES (p_group_key, v_now)
  ON CONFLICT (group_key) DO UPDATE
    SET last_alerted_at = EXCLUDED.last_alerted_at
    WHERE public.crash_alert_state.last_alerted_at
      <= v_now - make_interval(secs => v_cooldown)
  RETURNING true INTO v_claimed;

  RETURN COALESCE(v_claimed, false);
END;
$$;

REVOKE ALL ON FUNCTION public.claim_crash_alert(text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.claim_crash_alert(text, integer) FROM anon;
REVOKE ALL ON FUNCTION public.claim_crash_alert(text, integer) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.claim_crash_alert(text, integer) TO service_role;
