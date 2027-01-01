-- Migration 63: Quote-to-Appointment conversion links & deposit tracking.
-- Forward-only, idempotent, non-destructive.
-- Adds deposit status/amount tracking to quotes and appointments plus optional
-- same-org composite links between a quote and the appointment booked from it.

BEGIN;

-- 1. Ensure quotes supports composite org-aware FKs.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'quotes_org_id_id_unique'
      AND conrelid = 'public.quotes'::regclass
  ) THEN
    ALTER TABLE public.quotes
      ADD CONSTRAINT quotes_org_id_id_unique UNIQUE (org_id, id);
  END IF;
END;
$$;

-- 2. Deposit & conversion columns on public.quotes.
ALTER TABLE public.quotes
  ADD COLUMN IF NOT EXISTS deposit_status text NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS deposit_amount_paid double precision NOT NULL DEFAULT 0.0,
  ADD COLUMN IF NOT EXISTS converted_appointment_id uuid;

ALTER TABLE public.quotes
  DROP CONSTRAINT IF EXISTS quotes_deposit_status_check;
ALTER TABLE public.quotes
  ADD CONSTRAINT quotes_deposit_status_check
  CHECK (deposit_status IN ('pending', 'paid', 'waived', 'refunded'));

ALTER TABLE public.quotes
  DROP CONSTRAINT IF EXISTS quotes_deposit_amount_paid_check;
ALTER TABLE public.quotes
  ADD CONSTRAINT quotes_deposit_amount_paid_check
  CHECK (deposit_amount_paid >= 0);

-- 3. Deposit & source-quote columns on public.appointments.
ALTER TABLE public.appointments
  ADD COLUMN IF NOT EXISTS deposit_amount double precision NOT NULL DEFAULT 0.0,
  ADD COLUMN IF NOT EXISTS deposit_status text NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS source_quote_id uuid;

ALTER TABLE public.appointments
  DROP CONSTRAINT IF EXISTS appointments_deposit_amount_check;
ALTER TABLE public.appointments
  ADD CONSTRAINT appointments_deposit_amount_check
  CHECK (deposit_amount >= 0);

ALTER TABLE public.appointments
  DROP CONSTRAINT IF EXISTS appointments_deposit_status_check;
ALTER TABLE public.appointments
  ADD CONSTRAINT appointments_deposit_status_check
  CHECK (deposit_status IN ('none', 'pending', 'paid', 'waived', 'refunded'));

-- 4. Composite same-org FKs (column-targeted ON DELETE SET NULL so org_id stays NOT NULL).
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'quotes_org_converted_appointment_fkey'
      AND conrelid = 'public.quotes'::regclass
  ) THEN
    ALTER TABLE public.quotes
      ADD CONSTRAINT quotes_org_converted_appointment_fkey
      FOREIGN KEY (org_id, converted_appointment_id)
      REFERENCES public.appointments (org_id, id)
      ON DELETE SET NULL (converted_appointment_id);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'appointments_org_source_quote_fkey'
      AND conrelid = 'public.appointments'::regclass
  ) THEN
    ALTER TABLE public.appointments
      ADD CONSTRAINT appointments_org_source_quote_fkey
      FOREIGN KEY (org_id, source_quote_id)
      REFERENCES public.quotes (org_id, id)
      ON DELETE SET NULL (source_quote_id);
  END IF;
END;
$$;

CREATE INDEX IF NOT EXISTS quotes_org_converted_appointment_idx
  ON public.quotes (org_id, converted_appointment_id)
  WHERE converted_appointment_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS appointments_org_source_quote_idx
  ON public.appointments (org_id, source_quote_id)
  WHERE source_quote_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS appointments_org_deposit_status_idx
  ON public.appointments (org_id, deposit_status)
  WHERE is_deleted = false AND deposit_status IN ('pending', 'paid');

COMMIT;
