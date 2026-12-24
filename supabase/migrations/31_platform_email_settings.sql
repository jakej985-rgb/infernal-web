-- Platform admin email sender settings.
--
-- Platform admins (role su) can connect one SMTP server for platform email
-- such as shop invitations. When no SMTP or Google connection is set, the app
-- opens the system email app instead. Google is shown in the app as coming
-- soon and is not set up yet.
--
-- The settings row is readable by platform admins only. Writes and the SMTP
-- password go through the platform-email Edge Function with the service role.
-- The secrets table has no client access policy at all.

CREATE TABLE IF NOT EXISTS public.platform_email_settings (
  id smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  type text,
  smtp_connected boolean NOT NULL DEFAULT false,
  smtp_host text,
  smtp_port integer NOT NULL DEFAULT 587 CHECK (smtp_port BETWEEN 1 AND 65535),
  smtp_user text,
  google_connected boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT platform_email_settings_type_check
    CHECK (type IS NULL OR type IN ('smtp', 'google'))
);

INSERT INTO public.platform_email_settings (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.platform_email_secrets (
  id smallint PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  smtp_password text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.platform_email_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_email_secrets ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "platform_admins_select_platform_email_settings"
  ON public.platform_email_settings;
CREATE POLICY "platform_admins_select_platform_email_settings"
ON public.platform_email_settings
FOR SELECT
TO authenticated
USING (public.is_platform_admin());

DROP POLICY IF EXISTS "platform_admins_insert_platform_email_settings"
  ON public.platform_email_settings;
DROP POLICY IF EXISTS "platform_admins_update_platform_email_settings"
  ON public.platform_email_settings;
DROP POLICY IF EXISTS "platform_admins_delete_platform_email_settings"
  ON public.platform_email_settings;

DROP POLICY IF EXISTS "Block all client access to platform_email_secrets"
  ON public.platform_email_secrets;
CREATE POLICY "Block all client access to platform_email_secrets"
ON public.platform_email_secrets
TO public
USING (false)
WITH CHECK (false);

REVOKE ALL ON public.platform_email_settings FROM anon;
REVOKE ALL ON public.platform_email_settings FROM authenticated;
GRANT SELECT ON public.platform_email_settings TO authenticated;
GRANT ALL ON public.platform_email_settings TO service_role;

REVOKE ALL ON public.platform_email_secrets FROM anon, authenticated;
GRANT ALL ON public.platform_email_secrets TO service_role;
