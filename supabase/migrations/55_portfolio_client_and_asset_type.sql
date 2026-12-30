-- Migration 55: Optional client association and asset type for external portfolio items.
-- Forward-only, backward-compatible migration: existing rows default to client_id = NULL,
-- asset_type = 'portfolio' and continue loading/deleting via saved external_object_id.

BEGIN;

ALTER TABLE public.portfolio_items
  ADD COLUMN IF NOT EXISTS client_id uuid
    REFERENCES public.clients(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS asset_type text NOT NULL DEFAULT 'portfolio';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'portfolio_items_asset_type_check'
      AND conrelid = 'public.portfolio_items'::regclass
  ) THEN
    ALTER TABLE public.portfolio_items
      ADD CONSTRAINT portfolio_items_asset_type_check
      CHECK (asset_type IN ('portfolio', 'stencil'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS portfolio_items_org_client_idx
  ON public.portfolio_items (organization_id, client_id, created_at DESC);

COMMIT;
