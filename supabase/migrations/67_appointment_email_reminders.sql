-- Migration 67: Automated appointment booking confirmation & reminder emails.
-- Forward-only, idempotent, non-destructive.
-- Reuses the existing public.communications -> on_communication_changes ->
-- pg_net -> send-email webhook pipeline (zero new Edge Functions, $0/mo).
--
-- Adds:
--   * Per-shop settings on public.integration_settings (with column-level
--     SELECT grants for authenticated matching Migration 62).
--   * Tracking columns on public.appointments so confirmations fire once per
--     booking and reminders fire once per scheduled start_time (automatically
--     re-arming if an appointment is rescheduled).
--   * RPC update_appointment_email_settings(p_org_id, p_confirmations_enabled,
--     p_reminders_enabled, p_reminder_hours) for active shop admins/owners.
--   * Trigger queue_appointment_confirmation_email() (AFTER INSERT).
--   * Function queue_due_appointment_reminders() scheduled via pg_cron every
--     15 minutes when pg_cron is available (Supabase Free supports pg_cron).

BEGIN;

-- 1. Per-shop configuration on public.integration_settings.
ALTER TABLE public.integration_settings
  ADD COLUMN IF NOT EXISTS appointment_confirmations_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS appointment_reminders_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS appointment_reminder_hours integer NOT NULL DEFAULT 24;

ALTER TABLE public.integration_settings
  DROP CONSTRAINT IF EXISTS integration_settings_reminder_hours_check;
ALTER TABLE public.integration_settings
  ADD CONSTRAINT integration_settings_reminder_hours_check
  CHECK (appointment_reminder_hours IN (2, 12, 24, 48));

-- Expose only the new non-secret columns to authenticated (Migration 62 pattern).
GRANT SELECT (
  appointment_confirmations_enabled,
  appointment_reminders_enabled,
  appointment_reminder_hours
) ON TABLE public.integration_settings TO authenticated;

-- 2. Idempotent delivery tracking columns on public.appointments.
ALTER TABLE public.appointments
  ADD COLUMN IF NOT EXISTS confirmation_email_sent_at timestamptz,
  ADD COLUMN IF NOT EXISTS reminder_email_sent_at timestamptz,
  ADD COLUMN IF NOT EXISTS reminder_email_for_start_time timestamptz;

CREATE INDEX IF NOT EXISTS appointments_pending_reminder_idx
  ON public.appointments (start_time)
  WHERE is_deleted = false AND status = 'Scheduled';

-- 3. Self-service RPC for active shop admins/owners to update toggles & lead time.
CREATE OR REPLACE FUNCTION public.update_appointment_email_settings(
  p_org_id text,
  p_confirmations_enabled boolean,
  p_reminders_enabled boolean,
  p_reminder_hours integer
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
  v_org_id text := btrim(COALESCE(p_org_id, ''));
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;
  IF v_org_id = '' OR upper(v_org_id) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'invalid_org');
  END IF;
  IF p_reminder_hours IS NULL OR p_reminder_hours NOT IN (2, 12, 24, 48) THEN
    RETURN jsonb_build_object('status', 'invalid_reminder_hours');
  END IF;

  SELECT * INTO v_user FROM public.users WHERE id = v_uid;
  IF NOT FOUND
     OR v_user.is_deleted = true
     OR v_user.org_id IS DISTINCT FROM v_org_id
     OR lower(btrim(COALESCE(v_user.role, ''))) NOT IN ('admin', 'owner')
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT * INTO v_org FROM public.organizations WHERE id = v_org_id;
  IF NOT FOUND OR v_org.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  UPDATE public.integration_settings
  SET appointment_confirmations_enabled = COALESCE(p_confirmations_enabled, true),
      appointment_reminders_enabled = COALESCE(p_reminders_enabled, true),
      appointment_reminder_hours = p_reminder_hours,
      updated_at = now()
  WHERE org_id = v_org_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'email_not_configured');
  END IF;

  RETURN jsonb_build_object(
    'status', 'ok',
    'appointment_confirmations_enabled', COALESCE(p_confirmations_enabled, true),
    'appointment_reminders_enabled', COALESCE(p_reminders_enabled, true),
    'appointment_reminder_hours', p_reminder_hours
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_appointment_email_settings(text, boolean, boolean, integer)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_appointment_email_settings(text, boolean, boolean, integer)
  TO authenticated, service_role;

-- 4. Booking confirmation trigger (AFTER INSERT on public.appointments).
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

  SELECT COALESCE(NULLIF(btrim(s.shop_name), ''), o.name, 'Your Studio')
  INTO v_shop_name
  FROM public.organizations o
  LEFT JOIN public.settings s ON s.org_id = o.id
  WHERE o.id = NEW.org_id;

  v_shop_name := COALESCE(v_shop_name, 'Your Studio');
  v_client_name := NULLIF(
    btrim(COALESCE(v_client.first_name, '') || ' ' || COALESCE(v_client.last_name, '')),
    ''
  );
  v_client_name := COALESCE(v_client_name, NULLIF(btrim(COALESCE(NEW.client_name, '')), ''), 'Client');
  v_service := COALESCE(NULLIF(btrim(COALESCE(NEW.title, '')), ''), 'Appointment');
  v_when_text := to_char(NEW.start_time AT TIME ZONE 'UTC', 'FMDay, FMMon FMDD, YYYY "at" FMHH12:MI AM "UTC"');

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

DROP TRIGGER IF EXISTS trg_queue_appointment_confirmation_email
  ON public.appointments;
CREATE TRIGGER trg_queue_appointment_confirmation_email
  AFTER INSERT ON public.appointments
  FOR EACH ROW
  EXECUTE FUNCTION public.queue_appointment_confirmation_email();

-- 5. Scheduled reminder sweep (idempotent per appointment start_time).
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
      COALESCE(NULLIF(btrim(s.shop_name), ''), o.name, 'Your Studio') AS shop_name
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
    v_when_text := to_char(v_rec.start_time AT TIME ZONE 'UTC', 'FMDay, FMMon FMDD, YYYY "at" FMHH12:MI AM "UTC"');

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

-- 6. Schedule 15-minute sweep via pg_cron when available on the host.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron') THEN
    CREATE EXTENSION IF NOT EXISTS pg_cron;
  END IF;
  IF to_regclass('cron.job') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid)
    FROM cron.job
    WHERE jobname = 'infernal-appointment-reminders';
    PERFORM cron.schedule(
      'infernal-appointment-reminders',
      '*/15 * * * *',
      $job$SELECT public.queue_due_appointment_reminders();$job$
    );
  END IF;
END;
$$;

COMMIT;
