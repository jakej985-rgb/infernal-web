-- Platform admin shop view: single-scan database usage per shop.
--
-- Replaces platform_shop_db_stats from migration 30. The old function ran up
-- to three scans per table: one for row count and size, one for deleted rows,
-- and one for last activity. This version reads each table once and computes
-- all four values in one aggregate pass.
--
-- It also compares org_id directly instead of casting org_id::text, so an
-- index on org_id can be used when one exists. It returns counts, sizes and
-- dates only, never row data.

CREATE OR REPLACE FUNCTION public.platform_shop_db_stats(p_org_id text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  rec record;
  org_filter text;
  deleted_expr text;
  activity_expr text;
  row_count bigint;
  size_bytes bigint;
  deleted_count bigint;
  last_activity timestamptz;
  tables jsonb := '[]'::jsonb;
  total_rows bigint := 0;
  total_bytes bigint := 0;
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
      'total_bytes', 0,
      'total_deleted', 0,
      'last_activity', NULL
    );
  END IF;

  FOR rec IN
    SELECT
      c.table_name,
      bool_or(c.column_name = 'is_deleted') AS has_deleted,
      bool_or(c.column_name = 'created_at') AS has_created,
      bool_or(c.column_name = 'updated_at') AS has_updated,
      max(CASE WHEN c.column_name = 'org_id' THEN c.data_type END) AS org_id_type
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
    IF rec.org_id_type = 'text' THEN
      org_filter := 't.org_id = $1';
    ELSIF rec.org_id_type = 'uuid' THEN
      org_filter := 't.org_id = $1::uuid';
    ELSE
      org_filter := 't.org_id::text = $1';
    END IF;

    deleted_expr := CASE
      WHEN rec.has_deleted THEN
        'count(*) FILTER (WHERE t.is_deleted IS TRUE)'
      ELSE
        '0::bigint'
    END;

    activity_expr := CASE
      WHEN rec.has_created AND rec.has_updated THEN
        'max(greatest(t.created_at, t.updated_at))'
      WHEN rec.has_created THEN
        'max(t.created_at)'
      WHEN rec.has_updated THEN
        'max(t.updated_at)'
      ELSE
        'NULL::timestamptz'
    END;

    EXECUTE format(
      'SELECT count(*), coalesce(sum(pg_column_size(t)), 0), %s, %s ' ||
      'FROM public.%I t WHERE %s',
      deleted_expr, activity_expr, rec.table_name, org_filter
    )
    INTO row_count, size_bytes, deleted_count, last_activity
    USING p_org_id;

    total_rows := total_rows + row_count;
    total_bytes := total_bytes + size_bytes;
    total_deleted := total_deleted + deleted_count;
    IF last_activity IS NOT NULL
      AND (overall_last IS NULL OR last_activity > overall_last)
    THEN
      overall_last := last_activity;
    END IF;

    tables := tables || jsonb_build_object(
      'table_name', rec.table_name,
      'row_count', row_count,
      'size_bytes', size_bytes,
      'deleted_count', deleted_count,
      'last_activity', last_activity
    );
  END LOOP;

  RETURN jsonb_build_object(
    'tables', tables,
    'total_rows', total_rows,
    'total_bytes', total_bytes,
    'total_deleted', total_deleted,
    'last_activity', overall_last
  );
END;
$$;

REVOKE ALL ON FUNCTION public.platform_shop_db_stats(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.platform_shop_db_stats(text) FROM anon;
GRANT EXECUTE ON FUNCTION public.platform_shop_db_stats(text) TO authenticated;
