-- Platform admin shop view: database usage per shop.
--
-- Platform admins (role su) see a "Database usage" panel on the shop detail
-- page. RLS keeps shop data scoped to each shop, so the counts run through
-- this SECURITY DEFINER function. It counts rows per org-scoped table for one
-- shop. It returns counts and dates only, never row data.
--
-- The table list is read from the live schema: every base table in public
-- that has an org_id column. New org-scoped tables are included without a
-- change to this function.

CREATE OR REPLACE FUNCTION public.platform_shop_db_stats(p_org_id text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  rec record;
  row_count bigint;
  deleted_count bigint;
  last_activity timestamptz;
  tables jsonb := '[]'::jsonb;
  total_rows bigint := 0;
  total_deleted bigint := 0;
  overall_last timestamptz;
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object(
      'tables', tables,
      'total_rows', 0,
      'total_deleted', 0,
      'last_activity', NULL
    );
  END IF;

  FOR rec IN
    SELECT
      c.table_name,
      bool_or(c.column_name = 'is_deleted') AS has_deleted,
      bool_or(c.column_name = 'created_at') AS has_created,
      bool_or(c.column_name = 'updated_at') AS has_updated
    FROM information_schema.columns c
    JOIN information_schema.tables t
      ON t.table_schema = c.table_schema
      AND t.table_name = c.table_name
    WHERE c.table_schema = 'public'
      AND t.table_type = 'BASE TABLE'
    GROUP BY c.table_name
    HAVING bool_or(c.column_name = 'org_id')
    ORDER BY c.table_name
  LOOP
    EXECUTE format(
      'SELECT count(*) FROM public.%I WHERE org_id::text = $1',
      rec.table_name
    ) INTO row_count USING p_org_id;

    deleted_count := 0;
    IF rec.has_deleted THEN
      EXECUTE format(
        'SELECT count(*) FROM public.%I WHERE org_id::text = $1 AND is_deleted IS TRUE',
        rec.table_name
      ) INTO deleted_count USING p_org_id;
    END IF;

    last_activity := NULL;
    IF rec.has_created AND rec.has_updated THEN
      EXECUTE format(
        'SELECT max(greatest(created_at, updated_at)) FROM public.%I WHERE org_id::text = $1',
        rec.table_name
      ) INTO last_activity USING p_org_id;
    ELSIF rec.has_created THEN
      EXECUTE format(
        'SELECT max(created_at) FROM public.%I WHERE org_id::text = $1',
        rec.table_name
      ) INTO last_activity USING p_org_id;
    ELSIF rec.has_updated THEN
      EXECUTE format(
        'SELECT max(updated_at) FROM public.%I WHERE org_id::text = $1',
        rec.table_name
      ) INTO last_activity USING p_org_id;
    END IF;

    total_rows := total_rows + row_count;
    total_deleted := total_deleted + deleted_count;
    IF last_activity IS NOT NULL
      AND (overall_last IS NULL OR last_activity > overall_last)
    THEN
      overall_last := last_activity;
    END IF;

    tables := tables || jsonb_build_object(
      'table_name', rec.table_name,
      'row_count', row_count,
      'deleted_count', deleted_count,
      'last_activity', last_activity
    );
  END LOOP;

  RETURN jsonb_build_object(
    'tables', tables,
    'total_rows', total_rows,
    'total_deleted', total_deleted,
    'last_activity', overall_last
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_shop_db_stats(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.platform_shop_db_stats(text) FROM anon;
GRANT EXECUTE ON FUNCTION public.platform_shop_db_stats(text) TO authenticated;
