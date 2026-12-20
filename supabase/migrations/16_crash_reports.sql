-- Platform admin overview and crash reports.
--
-- Crash reports are written only by the report-crash Edge Function (service
-- role). Platform admins (role su) read them and mark them resolved. Other
-- client roles cannot read, insert or update them.
--
-- Platform admins also get read-only access to organizations so the platform
-- dashboard can list shops across the app.

-- ---------------------------------------------------------------------------
-- crash_reports
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.crash_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  app_version text,
  platform text,
  route text,
  user_id uuid,
  user_email text,
  error_message text NOT NULL,
  stack_trace text,
  resolved boolean NOT NULL DEFAULT false,
  resolved_at timestamptz
);

CREATE INDEX IF NOT EXISTS crash_reports_created_at_idx
ON public.crash_reports (created_at DESC);

REVOKE ALL ON TABLE public.crash_reports FROM anon;
REVOKE ALL ON TABLE public.crash_reports FROM authenticated;
GRANT SELECT, UPDATE ON TABLE public.crash_reports TO authenticated;
GRANT ALL ON TABLE public.crash_reports TO service_role;

ALTER TABLE public.crash_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "platform_admins_select_crash_reports" ON public.crash_reports;
CREATE POLICY "platform_admins_select_crash_reports"
ON public.crash_reports
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admins_update_crash_reports" ON public.crash_reports;
CREATE POLICY "platform_admins_update_crash_reports"
ON public.crash_reports
FOR UPDATE
TO authenticated
USING (public.is_platform_admin())
WITH CHECK (public.is_platform_admin());

-- Platform admins may only change the resolved state. Everything else in a
-- report is fixed once the Edge Function stores it.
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
  THEN
    RAISE EXCEPTION 'Only resolved and resolved_at can change on crash reports.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS crash_reports_guard_update ON public.crash_reports;
CREATE TRIGGER crash_reports_guard_update
BEFORE UPDATE ON public.crash_reports
FOR EACH ROW
EXECUTE FUNCTION public.guard_crash_report_update();

-- ---------------------------------------------------------------------------
-- organizations: platform admins read all shops for the platform dashboard.
-- Shop members keep seeing only their own shop through the existing policy.
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "platform_admins_select_organizations" ON public.organizations;
CREATE POLICY "platform_admins_select_organizations"
ON public.organizations
FOR SELECT
TO authenticated
USING (public.is_platform_admin());
