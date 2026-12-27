-- Migration 46: Create staging/canonical public.inventory table (UUID PK),
-- tenant-scoped FK/checks/indexes, least-privilege grants, I-B RLS policies
-- (shop members SELECT; shop admins INSERT/UPDATE incl. soft-delete; no direct
-- hard DELETE; platform 'su' excluded), and idempotent Realtime membership.
--
-- Forward-only, non-destructive, and idempotent.
-- Target: staging/canonical schema baseline (do NOT run unreviewed on prod).

CREATE TABLE IF NOT EXISTS public.inventory (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text NOT NULL,
  name text NOT NULL,
  category text NOT NULL DEFAULT 'General',
  stock_quantity double precision NOT NULL DEFAULT 0.0,
  minimum_quantity double precision NOT NULL DEFAULT 5.0,
  unit text NOT NULL DEFAULT 'pcs',
  supplier text,
  last_ordered_at timestamptz,
  is_deleted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  CONSTRAINT inventory_org_id_nonempty_check CHECK (btrim(org_id) <> ''),
  CONSTRAINT inventory_name_nonempty_check CHECK (btrim(name) <> ''),
  CONSTRAINT inventory_stock_nonnegative_check CHECK (stock_quantity >= 0),
  CONSTRAINT inventory_minimum_nonnegative_check CHECK (minimum_quantity >= 0),
  CONSTRAINT inventory_org_id_fkey
    FOREIGN KEY (org_id) REFERENCES public.organizations(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS inventory_org_active_idx
  ON public.inventory (org_id)
  WHERE is_deleted = false;

-- Least-privilege grants (soft-delete via UPDATE; no hard DELETE/TRUNCATE/etc.)
REVOKE ALL ON TABLE public.inventory FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.inventory TO authenticated;
GRANT ALL ON TABLE public.inventory TO service_role;

ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;

-- I-B: Shop members read; shop admins create/update/soft-delete; 'su' excluded.
DROP POLICY IF EXISTS "shop_members_select_inventory" ON public.inventory;
CREATE POLICY "shop_members_select_inventory"
  ON public.inventory FOR SELECT TO authenticated
  USING (public.is_shop_member(org_id));

DROP POLICY IF EXISTS "shop_admins_insert_inventory" ON public.inventory;
CREATE POLICY "shop_admins_insert_inventory"
  ON public.inventory FOR INSERT TO authenticated
  WITH CHECK (public.is_shop_admin(org_id));

DROP POLICY IF EXISTS "shop_admins_update_inventory" ON public.inventory;
CREATE POLICY "shop_admins_update_inventory"
  ON public.inventory FOR UPDATE TO authenticated
  USING (public.is_shop_admin(org_id))
  WITH CHECK (public.is_shop_admin(org_id));

-- Idempotent Realtime publication membership.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = 'inventory'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.inventory;
    END IF;
  END IF;
END;
$$;
