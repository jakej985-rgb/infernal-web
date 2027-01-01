-- Migration 65: Signed private .ics calendar feed tokens (Apple/Outlook/Google).
-- Forward-only, idempotent, non-destructive.
-- Only SHA-256 digests of feed tokens are stored; raw tokens are returned ONCE
-- on rotation by `manage-calendar-feed`. Authenticated users can view only
-- non-secret metadata columns; writes happen strictly through Edge Functions.

BEGIN;

CREATE TABLE IF NOT EXISTS public.calendar_feed_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  label text NOT NULL DEFAULT 'Studio Calendar Feed',
  created_by uuid REFERENCES public.users(id) ON DELETE SET NULL,
  last_accessed_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  CONSTRAINT calendar_feed_tokens_org_nonempty_check CHECK (btrim(org_id) <> ''),
  CONSTRAINT calendar_feed_tokens_hash_hex_check CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT calendar_feed_tokens_label_len_check CHECK (char_length(btrim(label)) BETWEEN 1 AND 80)
);

CREATE INDEX IF NOT EXISTS calendar_feed_tokens_org_active_idx
  ON public.calendar_feed_tokens (org_id, created_at DESC)
  WHERE revoked_at IS NULL;

REVOKE ALL ON TABLE public.calendar_feed_tokens FROM PUBLIC, anon, authenticated;
GRANT SELECT (id, org_id, label, last_accessed_at, revoked_at, created_at)
  ON TABLE public.calendar_feed_tokens TO authenticated;
GRANT ALL ON TABLE public.calendar_feed_tokens TO service_role;

ALTER TABLE public.calendar_feed_tokens ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "calendar_feed_tokens_select_admin" ON public.calendar_feed_tokens;
CREATE POLICY "calendar_feed_tokens_select_admin"
  ON public.calendar_feed_tokens FOR SELECT TO authenticated
  USING (public.is_shop_admin(org_id));

COMMIT;
