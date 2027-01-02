-- Migration 71: Shop timezone for automated appointment emails & optional Reply-To email.
-- Forward-only, idempotent, non-destructive.
-- Preserves exact Migration 67 trigger and SECURITY DEFINER grant rules.

BEGIN;

ALTER TABLE public.settings
  ADD COLUMN IF NOT EXISTS timezone text NOT NULL DEFAULT 'America/Denver',
  ADD COLUMN IF NOT EXISTS reply_to_email text;

ALTER TABLE public.settings
  DROP CONSTRAINT IF EXISTS settings_timezone_len_check;
ALTER TABLE public.settings
  ADD CONSTRAINT settings_timezone_len_check
  CHECK (char_length(btrim(timezone)) BETWEEN 1 AND 64);

ALTER TABLE public.settings
  DROP CONSTRAINT IF EXISTS settings_reply_to_email_check;
ALTER TABLE public.settings
  ADD CONSTRAINT settings_reply_to_email_check
  CHECK (
    reply_to_email IS NULL
    OR btrim(reply_to_email) = ''
    OR btrim(reply_to_email) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
  );

-- Formats a UTC timestamptz in a validated IANA timezone (falling back to UTC)
-- with a DST-accurate zone abbreviation, restoring the caller session timezone.
CREATE OR REPLACE FUNCTION public.format_appointment_time_in_tz(
  p_ts timestamptz,
  p_timezone text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tz text;
  v_prev_tz text;
  v_formatted text;
BEGIN
  IF p_ts IS NULL THEN
    RETURN '';
  END IF;

  SELECT name
  INTO v_tz
  FROM pg_timezone_names
  WHERE name = btrim(COALESCE(p_timezone, ''))
  LIMIT 1;

  IF v_tz IS NULL THEN
    v_tz := 'UTC';
  END IF;

  v_prev_tz := current_setting('TimeZone');
  PERFORM set_config('TimeZone', v_tz, true);
  v_formatted := to_char(p_ts, 'FMDay, FMMon FMDD, YYYY "at" FMHH12:MI AM TZ');
  PERFORM set_config('TimeZone', v_prev_tz, true);

  RETURN v_formatted;
EXCEPTION
  WHEN OTHERS THEN
    IF v_prev_tz IS NOT NULL THEN
      PERFORM set_config('TimeZone', v_prev_tz, true);
    END IF;
    RETURN to_char(p_ts AT TIME ZONE 'UTC', 'FMDay, FMMon FMDD, YYYY "at" FMHH12:MI AM "UTC"');
END;
$$;

REVOKE ALL ON FUNCTION public.format_appointment_time_in_tz(timestamptz, text)
  FROM PUBLIC, anon, authenticated;

-- Update booking confirmation trigger function to format in shop timezone.
CREATE OR REPLACE FUNCTION public.queue_appointment_confirmation_email()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cfg public.integration_settings%ROWTYPE;
  v_client public.clients%ROWTYPE;
  v_shop_name text;
  v_shop_tz text;
  v_client_name text;
  v_when_text text;
  v_service text;
  v_subject text;
  v_body text;
BEGIN
  IF NEW.is_deleted = true
     OR NEW.status <> 'Scheduled'
     OR NEW.client_id IS NULL
     OR NEW.start_time IS NULL
     OR NEW.start_time <= now()
     OR NEW.confirmation_email_sent_at IS NOT NULL
  THEN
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
    btrim(COALESCE(v_client.first_name, '') || ' ' || COALESCE(v_client.last_name, '')),
    ''
  );
  v_client_name := COALESCE(v_client_name, NULLIF(btrim(COALESCE(NEW.client_name, '')), ''), 'Client');
  v_service := COALESCE(NULLIF(btrim(COALESCE(NEW.title, '')), ''), 'Appointment');
  v_when_text := public.format_appointment_time_in_tz(NEW.start_time, v_shop_tz);

  v_subject := format('Appointment Confirmed: %s — %s', v_service, v_shop_name);
  v_body := format(
    E'Hi %s,\n\nYour %s with %s is confirmed for %s.\n\nPlease bring a valid government-issued photo ID. Reply to this email if you need to reschedule.\n\nThanks,\n%s',
    v_client_name,
    v_service,
    v_shop_name,
    v_when_text,
    v_shop_name
  );

  UPDATE public.appointments
  SET confirmation_email_sent_at = now()
  WHERE id = NEW.id
    AND confirmation_email_sent_at IS NULL;

  IF FOUND THEN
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
      'Auto Confirmation',
      false
    );
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.queue_appointment_confirmation_email()
  FROM PUBLIC, anon, authenticated;

-- Update scheduled reminder sweep to format in shop timezone.
CREATE OR REPLACE FUNCTION public.queue_due_appointment_reminders()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rec record;
  v_queued integer := 0;
  v_client_name text;
  v_service text;
  v_when_text text;
  v_subject text;
  v_body text;
BEGIN
  FOR v_rec IN
    SELECT
      a.id,
      a.org_id,
      a.client_id,
      a.client_name AS apt_client_name,
      a.title,
      a.start_time,
      c.first_name,
      c.last_name,
      COALESCE(NULLIF(btrim(s.shop_name), ''), o.name, 'Your Studio') AS shop_name,
      COALESCE(NULLIF(btrim(s.timezone), ''), 'America/Denver') AS shop_timezone
    FROM public.appointments a
    JOIN public.integration_settings i ON i.org_id = a.org_id
    JOIN public.clients c
      ON c.id = a.client_id
     AND c.org_id = a.org_id
     AND c.is_deleted = false
    JOIN public.organizations o ON o.id = a.org_id AND o.status = 'active'
    LEFT JOIN public.settings s ON s.org_id = a.org_id
    WHERE a.is_deleted = false
      AND a.status = 'Scheduled'
      AND a.start_time > now()
      AND a.start_time <= now() + make_interval(hours => COALESCE(i.appointment_reminder_hours, 24))
      AND (
        a.reminder_email_sent_at IS NULL
        OR a.reminder_email_for_start_time IS DISTINCT FROM a.start_time
      )
      AND COALESCE(i.appointment_reminders_enabled, true) = true
      AND (
        (COALESCE(i.google_connected, false) = true
          AND COALESCE(i.google_email_enabled, true) = true)
        OR COALESCE(i.smtp_connected, false) = true
      )
      AND btrim(COALESCE(c.email, '')) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
    FOR UPDATE OF a SKIP LOCKED
  LOOP
    v_client_name := NULLIF(
      btrim(COALESCE(v_rec.first_name, '') || ' ' || COALESCE(v_rec.last_name, '')),
      ''
    );
    v_client_name := COALESCE(
      v_client_name,
      NULLIF(btrim(COALESCE(v_rec.apt_client_name, '')), ''),
      'Client'
    );
    v_service := COALESCE(NULLIF(btrim(COALESCE(v_rec.title, '')), ''), 'Appointment');
    v_when_text := public.format_appointment_time_in_tz(v_rec.start_time, v_rec.shop_timezone);

    v_subject := format('Reminder: %s — %s', v_service, v_rec.shop_name);
    v_body := format(
      E'Hi %s,\n\nFriendly reminder about your upcoming %s with %s on %s.\n\nPlease bring a valid government-issued photo ID. Reply to this email if you need to reschedule.\n\nSee you soon,\n%s',
      v_client_name,
      v_service,
      v_rec.shop_name,
      v_when_text,
      v_rec.shop_name
    );

    UPDATE public.appointments
    SET reminder_email_sent_at = now(),
        reminder_email_for_start_time = v_rec.start_time
    WHERE id = v_rec.id;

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
      v_rec.org_id,
      v_rec.client_id,
      v_client_name,
      'Email',
      'OUTBOUND',
      v_subject,
      v_body,
      now(),
      'PENDING',
      'Auto Reminder',
      false
    );

    v_queued := v_queued + 1;
  END LOOP;

  RETURN v_queued;
END;
$$;

REVOKE ALL ON FUNCTION public.queue_due_appointment_reminders()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.queue_due_appointment_reminders()
  TO service_role;

COMMIT;
