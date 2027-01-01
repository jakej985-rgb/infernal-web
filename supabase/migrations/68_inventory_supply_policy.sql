-- Migration 68: Parent-shop to contractor inventory supply policy.
-- Forward-only, idempotent, non-destructive.
--
-- Lets each shop declare whether it supplies:
--   * 'full'    - full tattoo inventory provided by the shop
--   * 'partial' - only selected categories (e.g., Ink, Needles, Gloves)
--   * 'none'    - contractor/artist brings their own supplies
--
-- Child sub-shops / independent contractors can read their parent shop's
-- supply policy via get_inventory_supply_policy() WITHOUT gaining any access
-- to the parent shop's raw inventory rows, stock quantities, or suppliers.

BEGIN;

ALTER TABLE public.organizations
  ADD COLUMN IF NOT EXISTS inventory_supply_mode text NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS inventory_supplied_categories text[] NOT NULL DEFAULT ARRAY[]::text[],
  ADD COLUMN IF NOT EXISTS inventory_supply_notes text;

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_inventory_supply_mode_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_inventory_supply_mode_check
  CHECK (inventory_supply_mode IN ('full', 'partial', 'none'));

ALTER TABLE public.organizations
  DROP CONSTRAINT IF EXISTS organizations_inventory_supply_notes_len_check;
ALTER TABLE public.organizations
  ADD CONSTRAINT organizations_inventory_supply_notes_len_check
  CHECK (inventory_supply_notes IS NULL OR char_length(inventory_supply_notes) <= 500);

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
    'supply_notes', v_org.inventory_supply_notes,
    'parent_policy', CASE
      WHEN v_parent.id IS NOT NULL THEN jsonb_build_object(
        'parent_name', COALESCE(v_parent_name, v_parent.name),
        'supply_mode', COALESCE(v_parent.inventory_supply_mode, 'none'),
        'supplied_categories', COALESCE(to_jsonb(v_parent.inventory_supplied_categories), '[]'::jsonb),
        'supply_notes', v_parent.inventory_supply_notes
      )
      ELSE NULL
    END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_inventory_supply_policy() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_inventory_supply_policy() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.update_inventory_supply_policy(
  p_supply_mode text,
  p_supplied_categories text[] DEFAULT ARRAY[]::text[],
  p_supply_notes text DEFAULT NULL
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
  v_categories text[];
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

  IF v_mode = 'partial' THEN
    SELECT COALESCE(array_agg(DISTINCT clean_cat ORDER BY clean_cat), ARRAY[]::text[])
    INTO v_categories
    FROM (
      SELECT left(btrim(cat), 40) AS clean_cat
      FROM unnest(COALESCE(p_supplied_categories, ARRAY[]::text[])) AS cat
      WHERE btrim(COALESCE(cat, '')) <> ''
      LIMIT 20
    ) cleaned;
  ELSE
    v_categories := ARRAY[]::text[];
  END IF;

  UPDATE public.organizations
  SET inventory_supply_mode = v_mode,
      inventory_supplied_categories = v_categories,
      inventory_supply_notes = v_notes,
      updated_at = now()
  WHERE id = v_org.id;

  RETURN jsonb_build_object(
    'status', 'ok',
    'org_id', v_org.id,
    'supply_mode', v_mode,
    'supplied_categories', to_jsonb(v_categories),
    'supply_notes', v_notes
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_inventory_supply_policy(text, text[], text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_inventory_supply_policy(text, text[], text)
  TO authenticated, service_role;

COMMIT;
