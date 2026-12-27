-- Restore public.communications.updated_at on environments whose table
-- drifted from 00_base_schema.sql. Without this column, complete_email_delivery()
-- fails with 42703 after SMTP acceptance and rolls back SENT status updates.

BEGIN;

ALTER TABLE public.communications
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

COMMIT;
