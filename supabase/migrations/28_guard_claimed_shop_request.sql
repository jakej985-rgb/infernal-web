-- Platform admins may update shop requests through RLS. Keep a claimed
-- request closed: a direct REST update or any non-service-role session must
-- not change a claimed request, including setting it back to approved.
--
-- The claim-shop-request Edge Function uses the service role. Its rollback
-- path moves a failed claim from claimed back to approved, so the service
-- role stays allowed. PostgREST runs REST calls as the service_role or
-- authenticated database role; current_user exposes that role here.

CREATE OR REPLACE FUNCTION public.guard_claimed_shop_request_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
BEGIN
  IF OLD.status = 'claimed' AND current_user <> 'service_role' THEN
    RAISE EXCEPTION 'Claimed shop requests cannot be changed by clients.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS requests_guard_claimed_update ON public.requests;
CREATE TRIGGER requests_guard_claimed_update
BEFORE UPDATE ON public.requests
FOR EACH ROW
EXECUTE FUNCTION public.guard_claimed_shop_request_update();
