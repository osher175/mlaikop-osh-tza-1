-- READ ONLY with respect to business data.
-- Run the whole script. The last statement is the result.
-- It creates two session-local functions in pg_temp and does not insert,
-- update, or delete any business row. The functions disappear when the
-- session ends.
--
-- Reporting boundary: the first instant of 1 January 2026 in Asia/Jerusalem,
-- which is the end of 31 December 2025. businesses has no timezone column in
-- the applied migrations. Asia/Jerusalem is the application timezone.
--
-- The business is the only non-deleted, non-test business. If that is not
-- unambiguous, the result is the identity list and coverage is not computed.
-- Counts and existence only. No costs, prices, names of products, or invented
-- balances. Current products.cost is reported separately and is not a
-- historical cost. Feasibility stays UNKNOWN: this statement does not assign
-- VERIFIED, RECONSTRUCTABLE, PARTIAL, or UNRECOVERABLE.

DROP FUNCTION IF EXISTS pg_temp.hi1_has_column(text, text);
CREATE FUNCTION pg_temp.hi1_has_column(p_table text, p_column text)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = p_table
      AND column_name = p_column
  );
$$;

DROP FUNCTION IF EXISTS pg_temp.historical_recovery_audit();
CREATE FUNCTION pg_temp.historical_recovery_audit()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
AS $audit$
DECLARE
  v_boundary timestamptz := timestamp '2026-01-01 00:00:00' AT TIME ZONE 'Asia/Jerusalem';
  v_where text := 'true';
  v_parts text := '''id'', b.id';
  v_eligible integer;
  v_business uuid;
  v_business_identity jsonb;
  v_identities jsonb;
  v_tables text[] := ARRAY[
    'inventory_actions', 'audit_logs', 'products',
    'purchase_orders', 'purchase_order_lines', 'purchase_order_events',
    'purchase_receipts', 'purchase_receipt_lines',
    'import_orders', 'import_order_items', 'import_receipts', 'import_receipt_items',
    'import_costs', 'import_cost_adjustments',
    'sale_transactions', 'sale_lines', 'sales_cycles'
  ];
  v_table text;
  v_known text[];
  v_time_col text;
  v_col text;
  v_rows bigint;
  v_before bigint;
  v_after bigint;
  v_null_time bigint;
  v_nonnull bigint;
  v_nulls bigint;
  v_fields jsonb;
  v_entry jsonb;
  v_coverage jsonb := '{}'::jsonb;
  v_physical jsonb := '[]'::jsonb;
  v_action_types jsonb;
  v_audit_actions jsonb;
  v_audit_keys jsonb;
  v_reconstruction jsonb;
  v_backdated bigint;
  v_fk text;
  v_has_business boolean;
  v_feasibility jsonb := jsonb_build_object(
    'historical_product_identity', 'UNKNOWN',
    'historical_quantities', 'UNKNOWN',
    'historical_unit_costs', 'UNKNOWN',
    'historical_total_inventory_valuation', 'UNKNOWN',
    'physical_inventory_count', 'UNKNOWN'
  );
BEGIN
  IF to_regclass('public.businesses') IS NULL THEN
    RETURN jsonb_build_object(
      'resolution', 'NONE',
      'reason', 'public.businesses is absent',
      'feasibility', v_feasibility
    );
  END IF;

  IF pg_temp.hi1_has_column('businesses', 'deleted_at') THEN
    v_where := v_where || ' AND deleted_at IS NULL';
  END IF;
  IF pg_temp.hi1_has_column('businesses', 'is_test') THEN
    v_where := v_where || ' AND is_test = false';
  END IF;
  IF pg_temp.hi1_has_column('businesses', 'name') THEN
    v_parts := v_parts || ', ''name'', b.name';
  END IF;
  IF pg_temp.hi1_has_column('businesses', 'tax_id') THEN
    v_parts := v_parts || ', ''tax_id'', b.tax_id';
  END IF;
  IF pg_temp.hi1_has_column('businesses', 'is_test') THEN
    v_parts := v_parts || ', ''is_test'', b.is_test';
  END IF;
  IF pg_temp.hi1_has_column('businesses', 'deleted_at') THEN
    v_parts := v_parts || ', ''deleted'', b.deleted_at IS NOT NULL';
  END IF;
  IF to_regclass('public.products') IS NOT NULL
     AND pg_temp.hi1_has_column('products', 'business_id') THEN
    v_parts := v_parts || ', ''products'', (SELECT count(*) FROM public.products p WHERE p.business_id = b.id)';
  END IF;

  EXECUTE 'SELECT count(*) FROM public.businesses WHERE ' || v_where INTO v_eligible;
  EXECUTE 'SELECT COALESCE(jsonb_agg(jsonb_build_object(' || v_parts || ') ORDER BY b.id), ''[]''::jsonb) FROM public.businesses b'
    INTO v_identities;

  IF v_eligible IS DISTINCT FROM 1 THEN
    RETURN jsonb_build_object(
      'resolution', CASE WHEN COALESCE(v_eligible, 0) = 0 THEN 'NONE' ELSE 'AMBIGUOUS' END,
      'eligible_businesses', COALESCE(v_eligible, 0),
      'identities', v_identities,
      'boundary', jsonb_build_object(
        'timezone', 'Asia/Jerusalem',
        'end_of_31_december_2025', v_boundary
      ),
      'coverage', NULL,
      'feasibility', v_feasibility,
      'classification_rule', 'Coverage was not computed because the business is not unambiguous. Feasibility stays UNKNOWN.'
    );
  END IF;

  EXECUTE 'SELECT id FROM public.businesses WHERE ' || v_where INTO v_business;
  EXECUTE 'SELECT jsonb_build_object(' || v_parts || ') FROM public.businesses b WHERE b.id = $1'
    INTO v_business_identity
    USING v_business;

  FOREACH v_table IN ARRAY v_tables LOOP
    IF to_regclass('public.' || v_table) IS NULL THEN
      v_coverage := v_coverage || jsonb_build_object(v_table, jsonb_build_object('present', false));
      CONTINUE;
    END IF;
    v_has_business := pg_temp.hi1_has_column(v_table, 'business_id');
    v_entry := jsonb_build_object('present', true, 'business_scoped', v_has_business);
    IF NOT v_has_business THEN
      v_coverage := v_coverage || jsonb_build_object(v_table, v_entry || jsonb_build_object(
        'rows', NULL,
        'reason', 'no business_id column; rows were not counted'
      ));
      CONTINUE;
    END IF;

    EXECUTE format('SELECT count(*) FROM public.%I WHERE business_id = $1', v_table)
      INTO v_rows USING v_business;
    v_entry := v_entry || jsonb_build_object('rows', v_rows);

    v_time_col := NULL;
    FOREACH v_col IN ARRAY ARRAY['timestamp', 'sold_at', 'received_at', 'posted_at', 'created_at', 'updated_at'] LOOP
      IF pg_temp.hi1_has_column(v_table, v_col) THEN
        v_time_col := v_col;
        EXIT;
      END IF;
    END LOOP;
    IF v_time_col IS NOT NULL THEN
      EXECUTE format(
        'SELECT count(*) FILTER (WHERE %I < $2), count(*) FILTER (WHERE %I >= $2), count(*) FILTER (WHERE %I IS NULL) FROM public.%I WHERE business_id = $1',
        v_time_col, v_time_col, v_time_col, v_table
      ) INTO v_before, v_after, v_null_time USING v_business, v_boundary;
      v_entry := v_entry || jsonb_build_object(
        'time_column', v_time_col,
        'on_or_before_boundary', v_before,
        'after_boundary', v_after,
        'null_time', v_null_time
      );
    END IF;

    v_fields := '{}'::jsonb;
    FOR v_col IN
      SELECT column_name
      FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = v_table
        AND (
          column_name ILIKE '%cost%'
          OR column_name IN ('quantity', 'barcode', 'brand_id', 'quantity_changed')
        )
    LOOP
      EXECUTE format(
        'SELECT count(*) FILTER (WHERE %I IS NOT NULL), count(*) FILTER (WHERE %I IS NULL) FROM public.%I WHERE business_id = $1',
        v_col, v_col, v_table
      ) INTO v_nonnull, v_nulls USING v_business;
      v_fields := v_fields || jsonb_build_object(v_col, jsonb_build_object(
        'present', v_nonnull,
        'missing', v_nulls
      ));
    END LOOP;
    IF v_fields <> '{}'::jsonb THEN
      v_entry := v_entry || jsonb_build_object('field_coverage', v_fields);
    END IF;
    v_coverage := v_coverage || jsonb_build_object(v_table, v_entry);
  END LOOP;

  IF to_regclass('public.inventory_actions') IS NOT NULL
     AND pg_temp.hi1_has_column('inventory_actions', 'business_id')
     AND pg_temp.hi1_has_column('inventory_actions', 'action_type')
     AND pg_temp.hi1_has_column('inventory_actions', 'timestamp') THEN
    EXECUTE $q$
      SELECT COALESCE(jsonb_object_agg(action_type, counts), '{}'::jsonb)
      FROM (
        SELECT action_type, jsonb_build_object(
          'rows', count(*),
          'on_or_before_boundary', count(*) FILTER (WHERE timestamp < $2),
          'after_boundary', count(*) FILTER (WHERE timestamp >= $2)
        ) AS counts
        FROM public.inventory_actions
        WHERE business_id = $1
        GROUP BY action_type
      ) s
    $q$ INTO v_action_types USING v_business, v_boundary;
  END IF;

  v_backdated := NULL;
  IF to_regclass('public.inventory_actions') IS NOT NULL
     AND pg_temp.hi1_has_column('inventory_actions', 'timestamp')
     AND pg_temp.hi1_has_column('inventory_actions', 'created_at')
     AND pg_temp.hi1_has_column('inventory_actions', 'business_id') THEN
    EXECUTE $q$
      SELECT count(*)
      FROM public.inventory_actions
      WHERE business_id = $1
        AND timestamp < $2
        AND created_at >= $2
    $q$ INTO v_backdated USING v_business, v_boundary;
  END IF;

  v_reconstruction := NULL;
  IF to_regclass('public.products') IS NOT NULL
     AND to_regclass('public.inventory_actions') IS NOT NULL
     AND pg_temp.hi1_has_column('products', 'business_id')
     AND pg_temp.hi1_has_column('products', 'quantity')
     AND pg_temp.hi1_has_column('inventory_actions', 'product_id')
     AND pg_temp.hi1_has_column('inventory_actions', 'timestamp')
     AND pg_temp.hi1_has_column('inventory_actions', 'business_id') THEN
    EXECUTE $q$
      SELECT jsonb_build_object(
        'products_now', count(*),
        'products_with_no_movement_after_boundary', count(*) FILTER (WHERE COALESCE(later.moves, 0) = 0),
        'products_with_a_later_movement', count(*) FILTER (WHERE COALESCE(later.moves, 0) > 0),
        'products_with_a_null_movement_timestamp', count(*) FILTER (WHERE COALESCE(later.null_times, 0) > 0),
        'products_with_no_movement_at_all', count(*) FILTER (WHERE later.product_id IS NULL),
        'earliest_movement', (SELECT min(timestamp) FROM public.inventory_actions WHERE business_id = $1),
        'latest_movement', (SELECT max(timestamp) FROM public.inventory_actions WHERE business_id = $1)
      )
      FROM public.products p
      LEFT JOIN (
        SELECT product_id,
               count(*) FILTER (WHERE timestamp >= $2) AS moves,
               count(*) FILTER (WHERE timestamp IS NULL) AS null_times
        FROM public.inventory_actions
        WHERE business_id = $1
        GROUP BY product_id
      ) later ON later.product_id = p.id
      WHERE p.business_id = $1
    $q$ INTO v_reconstruction USING v_business, v_boundary;
  END IF;

  v_audit_actions := NULL;
  v_audit_keys := NULL;
  IF to_regclass('public.audit_logs') IS NOT NULL
     AND pg_temp.hi1_has_column('audit_logs', 'business_id')
     AND pg_temp.hi1_has_column('audit_logs', 'action_type') THEN
    EXECUTE $q$
      SELECT COALESCE(jsonb_object_agg(action_type, n), '{}'::jsonb)
      FROM (
        SELECT action_type, count(*) AS n
        FROM public.audit_logs
        WHERE business_id = $1
          AND target_type = 'product'
        GROUP BY action_type
      ) s
    $q$ INTO v_audit_actions USING v_business;
  END IF;
  IF to_regclass('public.audit_logs') IS NOT NULL
     AND pg_temp.hi1_has_column('audit_logs', 'details')
     AND pg_temp.hi1_has_column('audit_logs', 'business_id') THEN
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'audit_logs'
        AND column_name = 'details' AND udt_name = 'jsonb'
    ) THEN
      EXECUTE $q$
        SELECT COALESCE(jsonb_agg(DISTINCT key ORDER BY key), '[]'::jsonb)
        FROM public.audit_logs a
        CROSS JOIN LATERAL jsonb_object_keys(COALESCE(a.details, '{}'::jsonb)) AS key
        WHERE a.business_id = $1
          AND a.target_type = 'product'
      $q$ INTO v_audit_keys USING v_business;
    END IF;
  END IF;

  SELECT c.confdeltype INTO v_fk
  FROM pg_constraint c
  JOIN pg_class t ON t.oid = c.conrelid
  JOIN pg_namespace n ON n.oid = t.relnamespace
  JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = ANY (c.conkey)
  WHERE n.nspname = 'public'
    AND t.relname = 'inventory_actions'
    AND c.contype = 'f'
    AND a.attname = 'product_id'
  LIMIT 1;

  v_known := ARRAY[
    'inventory_counts', 'stock_counts', 'inventory_snapshots', 'product_cost_events',
    'stocktakes', 'stock_takes', 'physical_counts', 'annual_inventory_counts'
  ];
  FOR v_table IN
    SELECT table_name
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND (
        table_name = ANY (v_known)
        OR table_name ~* '(stocktake|stock_count|inventory_count|physical_count|inventory_snapshot|stock_snapshot|annual_count)'
      )
  LOOP
    v_has_business := pg_temp.hi1_has_column(v_table, 'business_id');
    v_rows := NULL;
    IF v_has_business THEN
      EXECUTE format('SELECT count(*) FROM public.%I WHERE business_id = $1', v_table)
        INTO v_rows USING v_business;
    END IF;
    v_physical := v_physical || jsonb_build_array(jsonb_build_object(
      'table', v_table,
      'business_scoped', v_has_business,
      'rows', v_rows
    ));
  END LOOP;
  FOREACH v_table IN ARRAY v_known LOOP
    IF to_regclass('public.' || v_table) IS NULL
       AND NOT v_physical @> jsonb_build_array(jsonb_build_object('table', v_table)) THEN
      v_physical := v_physical || jsonb_build_array(jsonb_build_object(
        'table', v_table,
        'present', false
      ));
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'resolution', 'ONE_BUSINESS',
    'business', v_business_identity,
    'boundary', jsonb_build_object(
      'timezone', 'Asia/Jerusalem',
      'timezone_column_on_businesses', EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'businesses'
          AND column_name IN ('timezone', 'time_zone')
      ),
      'end_of_31_december_2025', v_boundary
    ),
    'coverage', v_coverage || jsonb_build_object(
      'movement_action_types', v_action_types,
      'movements_timestamp_before_boundary_but_created_after', v_backdated,
      'quantity_reconstruction_inputs', v_reconstruction,
      'product_audit_action_types', v_audit_actions,
      'product_audit_detail_keys', v_audit_keys,
      'inventory_actions_product_delete_action', v_fk,
      'candidate_count_or_snapshot_tables', v_physical,
      'current_product_cost_is_not_historical', true
    ),
    'feasibility', v_feasibility,
    'classification_rule', 'Coverage counts are evidence. This query does not promote a class. Missing product_cost_events is missing evidence, not a valuation class. Current products.cost is not substituted for a historical cost. A reconstructed quantity is not a physical inventory count.'
  );
END;
$audit$;

SELECT jsonb_pretty(pg_temp.historical_recovery_audit()) AS historical_recovery_audit;
