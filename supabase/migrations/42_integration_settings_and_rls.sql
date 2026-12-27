-- Migration 42: Create public.integration_settings with admin-only RLS,
-- Realtime publication membership, and hardened public.integration_secrets
-- table grants.
--
-- Note: integration_settings intentionally has NO smtp_password column; all
-- encrypted credentials live exclusively in public.integration_secrets, which
-- is service_role-only.
--
-- Forward-only and idempotent.

-- ---------------------------------------------------------------------------
-- 1. Create public.integration_settings
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.integration_settings (
  org_id text PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  type text,
  google_connected boolean NOT NULL DEFAULT false,
  google_email text,
  google_scopes text[],
  smtp_connected boolean NOT NULL DEFAULT false,
  smtp_host text,
  smtp_port integer NOT NULL DEFAULT 587,
  smtp_user text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT integration_settings_type_check
    CHECK (type IS NULL OR type IN ('google', 'smtp')),
  CONSTRAINT integration_settings_smtp_port_check
    CHECK (smtp_port BETWEEN 1 AND 65535)
);

-- ---------------------------------------------------------------------------
-- 2. Grants & admin-only SELECT RLS (all writes occur via service_role Edge
--    Functions; artists and platform 'su' cannot read or write)
-- ---------------------------------------------------------------------------

ALTER TABLE public.integration_settings ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.integration_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.integration_settings TO authenticated;
GRANT ALL ON TABLE public.integration_settings TO service_role;

DROP POLICY IF EXISTS "shop_admins_select_integration_settings" ON public.integration_settings;
CREATE POLICY "shop_admins_select_integration_settings"
  ON public.integration_settings
  FOR SELECT
  TO authenticated
  USING (public.is_shop_admin(org_id));

-- ---------------------------------------------------------------------------
-- 3. Add public.integration_settings to supabase_realtime idempotently
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'integration_settings'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.integration_settings;
    END IF;
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Harden public.integration_secrets grants (keep fail-closed RLS policy
--    and never publish secrets to Realtime)
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'integration_secrets'
    ) THEN
      ALTER PUBLICATION supabase_realtime DROP TABLE public.integration_secrets;
    END IF;
  END IF;
END;
$$;

ALTER TABLE public.integration_secrets ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.integration_secrets FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.integration_secrets TO service_role;
