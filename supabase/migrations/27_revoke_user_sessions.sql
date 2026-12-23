-- Platform admin shop view: sign-out help for shop users.
--
-- Supabase Auth admin signOut needs the target user's JWT, not their user id.
-- The shop-user-auth-help Edge Function uses the service role, so this helper
-- ends every auth session for one user id. Refresh tokens tied to those
-- sessions stop working at once. Access tokens already issued stay valid until
-- they expire, as with any Supabase Auth sign out.
--
-- Only the service role can call this function. The Edge Function checks that
-- the caller is an active platform admin and that the target is a shop user
-- before it calls this helper.

CREATE OR REPLACE FUNCTION public.revoke_user_sessions(p_user_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  deleted_count integer := 0;
BEGIN
  DELETE FROM auth.sessions WHERE user_id = p_user_id;
  GET DIAGNOSTICS deleted_count = ROW_COUNT;
  RETURN deleted_count;
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_user_sessions(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.revoke_user_sessions(uuid) FROM anon;
REVOKE ALL ON FUNCTION public.revoke_user_sessions(uuid) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_user_sessions(uuid) TO service_role;
