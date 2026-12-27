-- Add optional subject column for outbound emails and return it from
-- claim_email_delivery() so send-email preserves custom email subjects.

BEGIN;

ALTER TABLE public.communications
  ADD COLUMN IF NOT EXISTS subject text;

ALTER TABLE public.communications
  DROP CONSTRAINT IF EXISTS communications_subject_length_check;

ALTER TABLE public.communications
  ADD CONSTRAINT communications_subject_length_check
  CHECK (subject IS NULL OR char_length(subject) <= 200);

CREATE OR REPLACE FUNCTION public.claim_email_delivery(
  p_comm_id uuid,
  p_org_id text,
  p_lease_seconds integer DEFAULT 120
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_lease_secs integer := GREATEST(15, LEAST(600, COALESCE(p_lease_seconds, 120)));
  v_comm public.communications%ROWTYPE;
  v_claim public.email_delivery_claims%ROWTYPE;
  v_new_token uuid;
BEGIN
  IF p_comm_id IS NULL OR p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  SELECT * INTO v_comm
  FROM public.communications
  WHERE id = p_comm_id
    AND org_id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found');
  END IF;

  SELECT * INTO v_claim
  FROM public.email_delivery_claims
  WHERE comm_id = p_comm_id
  FOR UPDATE;

  IF FOUND THEN
    IF v_claim.org_id IS DISTINCT FROM p_org_id THEN
      RETURN jsonb_build_object('status', 'not_found');
    END IF;

    IF v_claim.status IN ('SENT', 'FAILED', 'UNCERTAIN') THEN
      RETURN jsonb_build_object(
        'status', 'already_handled',
        'claim_status', v_claim.status
      );
    END IF;

    IF v_claim.lease_expires_at > v_now THEN
      RETURN jsonb_build_object(
        'status', 'already_claimed',
        'claim_status', 'CLAIMED'
      );
    END IF;

    UPDATE public.email_delivery_claims
    SET status = 'UNCERTAIN',
        error_code = 'claim_expired',
        completed_at = v_now
    WHERE comm_id = p_comm_id;

    UPDATE public.communications
    SET status = 'FAILED',
        sent_at = v_now,
        updated_at = v_now
    WHERE id = p_comm_id
      AND org_id = p_org_id
      AND status = 'PENDING';

    RETURN jsonb_build_object(
      'status', 'uncertain',
      'claim_status', 'UNCERTAIN'
    );
  END IF;

  IF v_comm.type <> 'Email'
     OR v_comm.direction <> 'OUTBOUND'
     OR v_comm.status <> 'PENDING'
  THEN
    RETURN jsonb_build_object(
      'status', 'not_pending',
      'comm_status', v_comm.status
    );
  END IF;

  v_new_token := gen_random_uuid();
  INSERT INTO public.email_delivery_claims (
    comm_id, org_id, claim_token, status, claimed_at, lease_expires_at
  ) VALUES (
    p_comm_id,
    p_org_id,
    v_new_token,
    'CLAIMED',
    v_now,
    v_now + make_interval(secs => v_lease_secs)
  );

  RETURN jsonb_build_object(
    'status', 'claimed',
    'claim_token', v_new_token,
    'comm', jsonb_build_object(
      'id', v_comm.id,
      'org_id', v_comm.org_id,
      'client_id', v_comm.client_id,
      'subject', v_comm.subject,
      'content', v_comm.content
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.claim_email_delivery(uuid, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_email_delivery(uuid, text, integer) TO service_role;

COMMIT;
