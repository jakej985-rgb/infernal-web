-- Migration 72: Automated appointment reschedule and cancellation emails.
-- Forward-only, idempotent, non-destructive.
-- Reuses public.communications -> send-email webhook pipeline and Migration 71's
-- public.format_appointment_time_in_tz() helper ($0/mo, zero new Edge Functions).

BEGIN;

CREATE OR REPLACE FUNCTION public.queue_appointment_update_email()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_event text;
  v_cfg public.integration_settings%ROWTYPE;
  v_client public.clients%ROWTYPE;
  v_shop_name text;
  v_shop_tz text;
  v_client_name text;
  v_service text;
  v_new_when text;
  v_old_when text;
  v_subject text;
  v_body text;
  v_author text;
BEGIN
  IF NEW.is_deleted = true
     OR NEW.client_id IS NULL
     OR OLD.status NOT IN ('Scheduled', 'In Progress')
  THEN
    RETURN NEW;
  END IF;

  IF NEW.status = 'Scheduled'
     AND NEW.start_time IS NOT NULL
     AND NEW.start_time IS DISTINCT FROM OLD.start_time
     AND NEW.start_time > now()
  THEN
    v_event := 'rescheduled';
  ELSIF NEW.status = 'Cancelled'
     AND OLD.status IS DISTINCT FROM 'Cancelled'
     AND NEW.start_time IS NOT NULL
     AND NEW.start_time > now()
  THEN
    v_event := 'cancelled';
  ELSE
    RETURN NEW;
  END IF;

  SELECT * INTO v_cfg
  FROM public.integration_settings
  WHERE org_id = NEW.org_id;

  IF NOT FOUND
     OR COALESCE(v_cfg.appointment_confirmations_enabled, true) = false
     OR NOT (
       (COALESCE(v_cfg.google_connected, false) = true
         AND COALESCE(v_cfg.google_email_enabled, true) = true)
       OR COALESCE(v_cfg.smtp_connected, false) = true
     )
  THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_client
  FROM public.clients
  WHERE id = NEW.client_id
    AND org_id = NEW.org_id
    AND is_deleted = false;

  IF NOT FOUND
     OR btrim(COALESCE(v_client.email, '')) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
  THEN
    RETURN NEW;
  END IF;

  SELECT
    COALESCE(NULLIF(btrim(s.shop_name), ''), o.name, 'Your Studio'),
    COALESCE(NULLIF(btrim(s.timezone), ''), 'America/Denver')
  INTO v_shop_name, v_shop_tz
  FROM public.organizations o
  LEFT JOIN public.settings s ON s.org_id = o.id
  WHERE o.id = NEW.org_id;

  v_shop_name := COALESCE(v_shop_name, 'Your Studio');
  v_shop_tz := COALESCE(v_shop_tz, 'America/Denver');
  v_client_name := NULLIF(
    btrim(
      COALESCE(v_client.first_name, '') || ' ' ||
      COALESCE(v_client.last_name, '')
    ),
    ''
  );
  v_client_name := COALESCE(
    v_client_name,
    NULLIF(btrim(COALESCE(NEW.client_name, '')), ''),
    'Client'
  );
  v_service := COALESCE(NULLIF(btrim(COALESCE(NEW.title, '')), ''), 'Appointment');
  v_new_when := public.format_appointment_time_in_tz(NEW.start_time, v_shop_tz);

  IF v_event = 'rescheduled' THEN
    v_old_when := public.format_appointment_time_in_tz(OLD.start_time, v_shop_tz);
    v_author := 'Auto Reschedule';
    v_subject := format('Appointment Rescheduled: %s — %s', v_service, v_shop_name);
    v_body := format(
      E'Hi %s,\n\nYour %s with %s has been rescheduled.\n\nNew time: %s\nPrevious time: %s\n\nPlease bring a valid government-issued photo ID. Reply to this email if you have any questions.\n\nThanks,\n%s',
      v_client_name,
      v_service,
      v_shop_name,
      v_new_when,
      v_old_when,
      v_shop_name
    );
  ELSE
    v_author := 'Auto Cancellation';
    v_subject := format('Appointment Cancelled: %s — %s', v_service, v_shop_name);
    v_body := format(
      E'Hi %s,\n\nYour %s with %s scheduled for %s has been cancelled.\n\nReply to this email whenever you would like to rebook.\n\nThanks,\n%s',
      v_client_name,
      v_service,
      v_shop_name,
      v_new_when,
      v_shop_name
    );
  END IF;

  INSERT INTO public.communications (
    id,
    org_id,
    client_id,
    client_name,
    type,
    direction,
    subject,
    content,
    sent_at,
    status,
    last_modified_by,
    is_deleted
  ) VALUES (
    gen_random_uuid(),
    NEW.org_id,
    v_client.id,
    v_client_name,
    'Email',
    'OUTBOUND',
    v_subject,
    v_body,
    now(),
    'PENDING',
    v_author,
    false
  );

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.queue_appointment_update_email()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_queue_appointment_update_email
  ON public.appointments;
CREATE TRIGGER trg_queue_appointment_update_email
  AFTER UPDATE ON public.appointments
  FOR EACH ROW
  EXECUTE FUNCTION public.queue_appointment_update_email();

COMMIT;
