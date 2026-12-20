-- Platform admins can delete old or spam crash reports from the app.
-- Other client roles have no delete privilege or policy. The report contents
-- stay immutable for updates (see migration 16).

GRANT DELETE ON TABLE public.crash_reports TO authenticated;

DROP POLICY IF EXISTS "platform_admins_delete_crash_reports" ON public.crash_reports;
CREATE POLICY "platform_admins_delete_crash_reports"
ON public.crash_reports
FOR DELETE
TO authenticated
USING (public.is_platform_admin());
