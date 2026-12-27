-- ============================================================================
-- Package D5: public.integration_settings RLS (Migration 42 Design Reference)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- DESIGN BASIS (staging Migration 42 + Edge Function checks):
--   * Shop admins: SELECT only (non-secret status fields; pair with Package B
--     once integration_service.dart stops issuing SELECT * or smtp_password is
--     dropped after nightly Edge Function rollout!).
--   * All writes occur exclusively through service_role Edge Functions
--     (save-smtp-config, disconnect-integration, auth-google), each validating
--     isAuthorizedShopCaller(callerProfile, orgId, ["admin"]).
--   * Artists, platform 'su', and anon: DENIED (zero SELECT/INSERT/UPDATE/DELETE).
--
-- IMPORTANT NOTE ON FLUTTER UI:
--   * IntegrationsPage currently lacks a router/UI admin guard, so non-admin
--     artists visiting /settings/integrations will see IntegrationConfig.empty()
--     under this policy (safe fail-closed; adding a UI guard is recommended).
-- ============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.is_shop_admin(text)') IS NULL THEN
    RAISE EXCEPTION 'Package D5 aborted: Package C helpers missing.';
  END IF;
END;
$$;

-- Note: Keep column-level grant from Package B if already applied!
-- If Package B has NOT yet been applied, uncomment the column list below after
-- resolving the .stream() SELECT * compatibility note in Package B.
REVOKE ALL ON TABLE public.integration_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT (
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
) ON TABLE public.integration_settings TO authenticated;
GRANT ALL ON TABLE public.integration_settings TO service_role;

DROP POLICY IF EXISTS "shop_admins_select_integration_settings" ON public.integration_settings;
CREATE POLICY "shop_admins_select_integration_settings"
  ON public.integration_settings FOR SELECT TO authenticated
  USING (public.is_shop_admin(org_id));

ALTER TABLE public.integration_settings ENABLE ROW LEVEL SECURITY;

COMMIT;

-- ============================================================================
-- POST-CHANGE VERIFICATION (read-only)
-- ============================================================================
/*
SELECT relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname='integration_settings';
-- Expected: relrowsecurity=true.

SELECT policyname, roles, cmd, qual FROM pg_policies
WHERE schemaname='public' AND tablename='integration_settings';
-- Expected: 1 SELECT policy (is_shop_admin(org_id)), zero INSERT/UPDATE/DELETE.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- PROHIBITED: NEVER disable RLS or grant INSERT/UPDATE/DELETE or smtp_password
-- SELECT to authenticated/anon/PUBLIC.
-- If Flutter watchConfig() fails with 42501 on SELECT * before client update,
-- update integration_service.dart to explicit column select (or drop unused
-- smtp_password after nightly Edge Functions are deployed to production).
