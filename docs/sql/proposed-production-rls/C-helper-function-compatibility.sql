-- ============================================================================
-- Package C: Hardened Shop Helper Functions (Text-ID Compatible)
-- Target:    Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:    PROPOSED ONLY — NOT EXECUTED
-- Auth:      NOT AUTHORIZED — DO NOT EXECUTE
-- ============================================================================
--
-- PURPOSE:
--   * Deploys the 4 hardened shop authorization helpers from Migration 36
--     (current_shop_org_id, current_shop_admin_org_id, is_shop_member,
--     is_shop_admin) without modifying legacy is_org_admin()/current_org_id().
--   * Already casts u.id::text = (SELECT auth.uid())::text, so these work
--     identically on production's text public.users.id AND future uuid users.id!
--   * Strictly excludes platform 'su', NULL/empty org_id, and deleted users.
--   * Explicit SET search_path = public, pg_temp; zero user_metadata reliance.
--   * Restricts EXECUTE strictly to authenticated and service_role.
--
-- PRECONDITIONS:
--   1. Separately authorized aggregate audit confirms active 'owner' role count
--      on public.users (legacy prod is_org_admin() checked 'su','admin','owner').
--      If active 'owner' rows exist, decide whether to migrate them to 'admin'
--      BEFORE enabling Package D policies referencing is_shop_admin().
--   2. Confirm owner role is postgres (or non-privileged migration owner).
--
-- APPLICATION COMPATIBILITY DEPENDENCIES:
--   * Zero breaking change on deployment — existing policies/queries are untouched.
--   * Must execute BEFORE Packages D1–D7.
--   * Separate follow-up (out of Package C): harden legacy current_org_id(),
--     is_org_admin(), is_platform_admin(), and trigger functions
--     (on_appointment_changes, on_client_changes, on_communication_created)
--     per Migration 41 §5–6 once legacy callers are verified.
-- ============================================================================

BEGIN;

-- Note: Placed in public to match existing staging migrations 36/41/42/46/47
-- and RLS helper references. Locked down with REVOKE FROM PUBLIC, anon.
CREATE OR REPLACE FUNCTION public.current_shop_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.org_id
  FROM public.users u
  WHERE u.id::text = (SELECT auth.uid())::text
    AND u.is_deleted = false
    AND u.org_id IS NOT NULL
    AND btrim(u.org_id) <> ''
    AND lower(btrim(u.role)) IN ('admin', 'artist')
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.current_shop_admin_org_id()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT u.org_id
  FROM public.users u
  WHERE u.id::text = (SELECT auth.uid())::text
    AND u.is_deleted = false
    AND u.org_id IS NOT NULL
    AND btrim(u.org_id) <> ''
    AND lower(btrim(u.role)) = 'admin'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.is_shop_member(p_org_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    p_org_id IS NOT NULL
      AND btrim(p_org_id) <> ''
      AND p_org_id = public.current_shop_org_id(),
    false
  );
$$;

CREATE OR REPLACE FUNCTION public.is_shop_admin(p_org_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    p_org_id IS NOT NULL
      AND btrim(p_org_id) <> ''
      AND p_org_id = public.current_shop_admin_org_id(),
    false
  );
$$;

-- Restrict EXECUTE strictly (fail closed for PUBLIC and anon).
REVOKE ALL ON FUNCTION public.current_shop_org_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.current_shop_admin_org_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_shop_member(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_shop_admin(text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.current_shop_org_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_shop_admin_org_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_shop_member(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_shop_admin(text) TO authenticated, service_role;

COMMIT;

-- ============================================================================
-- Optional separate hardening for trigger functions (does NOT break triggers!):
-- Review before applying; matches staging Migration 41 §5.
-- ============================================================================
/*
-- PROPOSED ONLY — NOT EXECUTED
REVOKE ALL ON FUNCTION public.on_appointment_changes() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.on_client_changes() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.on_communication_created() FROM PUBLIC, anon, authenticated;
ALTER FUNCTION public.on_appointment_changes() SET search_path = public, pg_temp;
ALTER FUNCTION public.on_client_changes() SET search_path = public, pg_temp;
ALTER FUNCTION public.on_communication_created() SET search_path = public, pg_temp;
*/

-- ============================================================================
-- POST-CHANGE VERIFICATION QUERIES (read-only)
-- ============================================================================
/*
SELECT p.proname,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef,
       p.proconfig,
       has_function_privilege('public', p.oid, 'EXECUTE') AS public_exec,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
       has_function_privilege('service_role', p.oid, 'EXECUTE') AS sr_exec
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('current_shop_org_id','current_shop_admin_org_id','is_shop_member','is_shop_admin')
ORDER BY 1;
-- Expected: owner=postgres, prosecdef=true, proconfig={search_path=public, pg_temp},
--           public_exec=false, anon_exec=false, auth_exec=true, sr_exec=true.
*/

-- ============================================================================
-- ROLLBACK SQL & RISK
-- ============================================================================
-- Safe ONLY while zero policies reference these functions (before D1–D7).
-- Never add 'su' or 'owner' silently or weaken search_path.
/*
-- PROPOSED ONLY — NOT EXECUTED (only valid before Packages D1–D7!)
DROP FUNCTION IF EXISTS public.is_shop_admin(text);
DROP FUNCTION IF EXISTS public.is_shop_member(text);
DROP FUNCTION IF EXISTS public.current_shop_admin_org_id();
DROP FUNCTION IF EXISTS public.current_shop_org_id();
*/
