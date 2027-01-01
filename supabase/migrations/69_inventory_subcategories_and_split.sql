-- Migration 69: Inventory subcategories, brand, structured attributes,
-- lot/expiration/cost/reorder fields, and shop-supplied vs independent split.
-- Forward-only, idempotent, non-destructive.
--
-- Also adds get_host_shop_shared_supplies() so contractors/sub-shops can see
-- a narrow, privacy-safe read-only catalog of items their host shop provides
-- (without exposing unit_cost, supplier, reorder_url, notes, or stock counts).

BEGIN;

ALTER TABLE public.inventory
  ADD COLUMN IF NOT EXISTS subcategory text,
  ADD COLUMN IF NOT EXISTS brand text,
  ADD COLUMN IF NOT EXISTS attributes jsonb NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS supplied_by text NOT NULL DEFAULT 'shop',
  ADD COLUMN IF NOT EXISTS lot_number text,
  ADD COLUMN IF NOT EXISTS expires_at date,
  ADD COLUMN IF NOT EXISTS unit_cost numeric(12, 2),
  ADD COLUMN IF NOT EXISTS notes text,
  ADD COLUMN IF NOT EXISTS reorder_url text;

ALTER TABLE public.inventory
  DROP CONSTRAINT IF EXISTS inventory_supplied_by_check;
ALTER TABLE public.inventory
  ADD CONSTRAINT inventory_supplied_by_check
  CHECK (supplied_by IN ('shop', 'independent'));

ALTER TABLE public.inventory
  DROP CONSTRAINT IF EXISTS inventory_unit_cost_check;
ALTER TABLE public.inventory
  ADD CONSTRAINT inventory_unit_cost_check
  CHECK (unit_cost IS NULL OR unit_cost >= 0);

ALTER TABLE public.inventory
  DROP CONSTRAINT IF EXISTS inventory_attributes_object_check;
ALTER TABLE public.inventory
  ADD CONSTRAINT inventory_attributes_object_check
  CHECK (jsonb_typeof(attributes) = 'object');

ALTER TABLE public.inventory
  DROP CONSTRAINT IF EXISTS inventory_notes_len_check;
ALTER TABLE public.inventory
  ADD CONSTRAINT inventory_notes_len_check
  CHECK (notes IS NULL OR char_length(notes) <= 1000);

ALTER TABLE public.inventory
  DROP CONSTRAINT IF EXISTS inventory_reorder_url_check;
ALTER TABLE public.inventory
  ADD CONSTRAINT inventory_reorder_url_check
  CHECK (
    reorder_url IS NULL
    OR btrim(reorder_url) = ''
    OR (
      char_length(reorder_url) <= 500
      AND reorder_url ~ '^https://[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}(/.*)?$'
    )
  );

CREATE INDEX IF NOT EXISTS inventory_org_supplied_cat_idx
  ON public.inventory (org_id, supplied_by, category)
  WHERE is_deleted = false;

CREATE INDEX IF NOT EXISTS inventory_org_expires_at_idx
  ON public.inventory (org_id, expires_at)
  WHERE is_deleted = false AND expires_at IS NOT NULL;

-- Narrow read-only host-shop supply catalog for linked contractors/sub-shops.
-- Exposes ONLY non-sensitive item metadata + in_stock / low_stock booleans.
CREATE OR REPLACE FUNCTION public.get_host_shop_shared_supplies()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE;
  v_org public.organizations%ROWTYPE;
  v_parent public.organizations%ROWTYPE;
  v_items jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR v_user.org_id IS NULL
     OR btrim(v_user.org_id) = ''
     OR upper(btrim(v_user.org_id)) = 'ADMIN'
  THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = v_user.org_id;

  IF NOT FOUND OR v_org.parent_org_id IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT * INTO v_parent
  FROM public.organizations
  WHERE id = v_org.parent_org_id
    AND status = 'active';

  IF NOT FOUND
     OR COALESCE(v_parent.inventory_supply_mode, 'none') NOT IN ('full', 'partial')
  THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', i.id,
        'name', i.name,
        'category', i.category,
        'subcategory', i.subcategory,
        'brand', i.brand,
        'attributes', COALESCE(i.attributes, '{}'::jsonb),
        'unit', i.unit,
        'in_stock', (i.stock_quantity > 0),
        'low_stock', (i.stock_quantity <= i.minimum_quantity)
      )
      ORDER BY i.category, COALESCE(i.subcategory, ''), i.name
    ),
    '[]'::jsonb
  )
  INTO v_items
  FROM public.inventory i
  WHERE i.org_id = v_parent.id
    AND i.is_deleted = false
    AND COALESCE(i.supplied_by, 'shop') = 'shop'
    AND (
      v_parent.inventory_supply_mode = 'full'
      OR lower(i.category) = ANY (
        SELECT lower(btrim(cat))
        FROM unnest(COALESCE(v_parent.inventory_supplied_categories, ARRAY[]::text[])) AS cat
      )
    );

  RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_host_shop_shared_supplies() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_host_shop_shared_supplies() TO authenticated, service_role;

COMMIT;
