-- Google integration IDs on appointments and clients.
--
-- Production received these columns from an old remote-only migration
-- (20260617201530). Keep them in the local migration chain so fresh
-- environments match production.

ALTER TABLE public.appointments
  ADD COLUMN IF NOT EXISTS google_event_id text;

ALTER TABLE public.clients
  ADD COLUMN IF NOT EXISTS google_contact_resource_name text;
