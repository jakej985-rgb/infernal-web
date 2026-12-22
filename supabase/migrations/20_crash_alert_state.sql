-- Alert state for the Crash Reports page and regression alerts.
--
-- report-crash records the result of each alert on the crash_alert_state row
-- and lets platform admins read that state in the Crash Reports page. Only
-- the service role can write the table or call claim_crash_alert.

ALTER TABLE public.crash_alert_state
  ADD COLUMN IF NOT EXISTS error_message text,
  ADD COLUMN IF NOT EXISTS last_status text,
  ADD COLUMN IF NOT EXISTS last_error text,
  ADD COLUMN IF NOT EXISTS last_attempt_at timestamptz;

GRANT SELECT ON TABLE public.crash_alert_state TO authenticated;

DROP POLICY IF EXISTS "platform_admins_select_crash_alert_state"
ON public.crash_alert_state;
CREATE POLICY "platform_admins_select_crash_alert_state"
ON public.crash_alert_state
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

-- Replaces the two-argument function. p_force skips the cooldown for a
-- regression in a resolved error group. p_error_message is saved so the
-- Crash Reports page can show the alert state for each group.
DROP FUNCTION IF EXISTS public.claim_crash_alert(text, integer);

CREATE OR REPLACE FUNCTION public.claim_crash_alert(
  p_group_key text,
  p_cooldown_seconds integer,
  p_error_message text DEFAULT NULL,
  p_force boolean DEFAULT false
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
  v_error_message text := NULLIF(btrim(COALESCE(p_error_message, '')), '');
BEGIN
  IF p_group_key IS NULL OR length(trim(p_group_key)) = 0 THEN
    RETURN false;
  END IF;

  INSERT INTO public.crash_alert_state (group_key, last_alerted_at, error_message)
  VALUES (p_group_key, v_now, v_error_message)
  ON CONFLICT (group_key) DO UPDATE
    SET last_alerted_at = EXCLUDED.last_alerted_at,
        error_message = COALESCE(EXCLUDED.error_message, public.crash_alert_state.error_message)
    WHERE COALESCE(p_force, false)
      OR public.crash_alert_state.last_alerted_at
        <= v_now - make_interval(secs => v_cooldown)
  RETURNING true INTO v_claimed;

  RETURN COALESCE(v_claimed, false);
END;
$$;

REVOKE ALL ON FUNCTION public.claim_crash_alert(text, integer, text, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.claim_crash_alert(text, integer, text, boolean) FROM anon;
REVOKE ALL ON FUNCTION public.claim_crash_alert(text, integer, text, boolean) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.claim_crash_alert(text, integer, text, boolean) TO service_role;
