-- Migration 70: Subcategory-level contractor inventory supply policy.
-- Forward-only, idempotent, non-destructive.
--
-- Adds organizations.inventory_supplied_subcategories (jsonb object mapping
-- category name -> array of supplied subcategories).
-- Semantics when inventory_supply_mode = 'partial':
--   * Category absent or mapped to [] => ALL subcategories in that category
--     are supplied by the shop (backward-compatible with Migration 68).
--   * Category mapped to non-empty array => ONLY those subcategories are
--     supplied by the shop; all others are contractor-supplied.

BEGIN;

ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS inventory_supplied_subcategories jsonb
  NOT NULL DEFAULT '{}'::jsonb;

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_inventory_supplied_subcategories_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_inventory_supplied_subcategories_check
  CHECK (jsonb_typeof(inventory_supplied_subcategories) = 'object');

CREATE OR REPLACE FUNCTION public.get_inventory_supply_policy()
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
  v_parent_name text;
  v_can_edit boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RETURN NULL;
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
    RETURN NULL;
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = v_user.org_id;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_can_edit := (
    v_org.status = 'active'
    AND lower(btrim(COALESCE(v_user.role, ''))) IN ('admin', 'owner')
  );

  IF v_org.parent_org_id IS NOT NULL THEN
    SELECT * INTO v_parent
    FROM public.organizations
    WHERE id = v_org.parent_org_id;
    IF FOUND THEN
      SELECT COALESCE(NULLIF(btrim(s.shop_name), ''), v_parent.name)
      INTO v_parent_name
      FROM public.organizations o
      LEFT JOIN public.settings s ON s.org_id = o.id
      WHERE o.id = v_parent.id;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'org_id', v_org.id,
    'org_type', v_org.org_type,
    'can_edit', v_can_edit,
    'supply_mode', COALESCE(v_org.inventory_supply_mode, 'none'),
    'supplied_categories', COALESCE(to_jsonb(v_org.inventory_supplied_categories), '[]'::jsonb),
    'supplied_subcategories', COALESCE(v_org.inventory_supplied_subcategories, '{}'::jsonb),
    'supply_notes', v_org.inventory_supply_notes,
    'parent_policy', CASE
      WHEN v_parent.id IS NOT NULL THEN jsonb_build_object(
        'parent_name', COALESCE(v_parent_name, v_parent.name),
        'supply_mode', COALESCE(v_parent.inventory_supply_mode, 'none'),
        'supplied_categories', COALESCE(to_jsonb(v_parent.inventory_supplied_categories), '[]'::jsonb),
        'supplied_subcategories', COALESCE(v_parent.inventory_supplied_subcategories, '{}'::jsonb),
        'supply_notes', v_parent.inventory_supply_notes
      )
      ELSE NULL
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_inventory_supply_policy() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_inventory_supply_policy() TO authenticated, service_role;

-- Drop the 3-arg overload so PostgREST resolves the 4-arg default cleanly.
DROP FUNCTION IF EXISTS public.update_inventory_supply_policy(text, text[], text);

CREATE OR REPLACE FUNCTION public.update_inventory_supply_policy(
  p_supply_mode text,
  p_supplied_categories text[] DEFAULT ARRAY[]::text[],
  p_supply_notes text DEFAULT NULL,
  p_supplied_subcategories jsonb DEFAULT '{}'::jsonb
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
  v_mode text := lower(btrim(COALESCE(p_supply_mode, '')));
  v_notes text := NULLIF(btrim(COALESCE(p_supply_notes, '')), '');
  v_raw_subcats jsonb := COALESCE(p_supplied_subcategories, '{}'::jsonb);
  v_categories text[];
  v_subcategories jsonb := '{}'::jsonb;
  v_kv record;
  v_canonical_cat text;
  v_subs jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('status', 'unauthorized');
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE id = v_uid;

  IF NOT FOUND
     OR v_user.is_deleted = true
     OR v_user.org_id IS NULL
     OR btrim(v_user.org_id) = ''
     OR upper(btrim(v_user.org_id)) = 'ADMIN'
     OR lower(btrim(COALESCE(v_user.role, ''))) NOT IN ('admin', 'owner')
  THEN
    RETURN jsonb_build_object('status', 'forbidden');
  END IF;

  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = v_user.org_id
  FOR UPDATE;

  IF NOT FOUND OR v_org.status <> 'active' THEN
    RETURN jsonb_build_object('status', 'organization_inactive');
  END IF;

  IF v_mode NOT IN ('full', 'partial', 'none') THEN
    RETURN jsonb_build_object('status', 'invalid_supply_mode');
  END IF;

  IF v_notes IS NOT NULL AND char_length(v_notes) > 500 THEN
    RETURN jsonb_build_object('status', 'notes_too_long');
  END IF;

  IF jsonb_typeof(v_raw_subcats) <> 'object' THEN
    RETURN jsonb_build_object('status', 'invalid_supplied_subcategories');
  END IF;

  IF v_mode = 'partial' THEN
    SELECT COALESCE(array_agg(DISTINCT clean_cat ORDER BY clean_cat), ARRAY[]::text[])
    INTO v_categories
    FROM (
      SELECT left(btrim(cat), 40) AS clean_cat
      FROM unnest(COALESCE(p_supplied_categories, ARRAY[]::text[])) AS cat
      WHERE btrim(COALESCE(cat, '')) <> ''
      LIMIT 20
    ) cleaned;

    FOR v_kv IN SELECT key, value FROM jsonb_each(v_raw_subcats) LOOP
      SELECT c INTO v_canonical_cat
      FROM unnest(v_categories) AS c
      WHERE lower(btrim(c)) = lower(btrim(v_kv.key))
      LIMIT 1;

      IF v_canonical_cat IS NULL THEN
        CONTINUE;
      END IF;

      IF jsonb_typeof(v_kv.value) <> 'array' THEN
        RETURN jsonb_build_object('status', 'invalid_supplied_subcategories');
      END IF;

      SELECT COALESCE(jsonb_agg(clean_sub ORDER BY clean_sub), '[]'::jsonb)
      INTO v_subs
      FROM (
        SELECT DISTINCT left(btrim(elem #>> '{}'), 40) AS clean_sub
        FROM jsonb_array_elements(v_kv.value) AS elem
        WHERE jsonb_typeof(elem) = 'string'
          AND btrim(elem #>> '{}') <> ''
        LIMIT 30
      ) sub_cleaned;

      IF jsonb_array_length(v_subs) > 0 THEN
        v_subcategories := v_subcategories || jsonb_build_object(v_canonical_cat, v_subs);
      END IF;
    END LOOP;
  ELSE
    v_categories := ARRAY[]::text[];
    v_subcategories := '{}'::jsonb;
  END IF;

  UPDATE public.organizations
  SET inventory_supply_mode = v_mode,
      inventory_supplied_categories = v_categories,
      inventory_supplied_subcategories = v_subcategories,
      inventory_supply_notes = v_notes,
      updated_at = now()
  WHERE id = v_org.id;

  RETURN jsonb_build_object(
    'status', 'ok',
    'org_id', v_org.id,
    'supply_mode', v_mode,
    'supplied_categories', to_jsonb(v_categories),
    'supplied_subcategories', v_subcategories,
    'supply_notes', v_notes
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_inventory_supply_policy(text, text[], text, jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_inventory_supply_policy(text, text[], text, jsonb)
  TO authenticated, service_role;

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
      OR (
        lower(i.category) = ANY (
          SELECT lower(btrim(cat))
          FROM unnest(COALESCE(v_parent.inventory_supplied_categories, ARRAY[]::text[])) AS cat
        )
        AND (
          NOT EXISTS (
            SELECT 1
            FROM jsonb_each(COALESCE(v_parent.inventory_supplied_subcategories, '{}'::jsonb)) kv
            WHERE lower(btrim(kv.key)) = lower(btrim(i.category))
              AND jsonb_typeof(kv.value) = 'array'
              AND jsonb_array_length(kv.value) > 0
          )
          OR EXISTS (
            SELECT 1
            FROM jsonb_each(COALESCE(v_parent.inventory_supplied_subcategories, '{}'::jsonb)) kv,
                 jsonb_array_elements(
                   CASE WHEN jsonb_typeof(kv.value) = 'array' THEN kv.value ELSE '[]'::jsonb END
                 ) elem
            WHERE lower(btrim(kv.key)) = lower(btrim(i.category))
              AND jsonb_typeof(elem) = 'string'
              AND btrim(COALESCE(i.subcategory, '')) <> ''
              AND lower(btrim(elem #>> '{}')) = lower(btrim(i.subcategory))
          )
        )
      )
    );

  RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_host_shop_shared_supplies() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_host_shop_shared_supplies() TO authenticated, service_role;

COMMIT;
