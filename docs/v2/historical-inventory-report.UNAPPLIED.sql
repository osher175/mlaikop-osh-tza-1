-- HI.3 historical inventory evidence. One read-only call, one statement snapshot.
-- Not applied. Do not copy this file into supabase/migrations until a separate approval.
--
-- Run this file as one script. Installation is one transaction. If any of the three
-- report functions already exists, the script aborts and installs nothing.
-- Execution rights are set explicitly: authenticated can execute all three functions.
-- PUBLIC, anon, and service_role cannot execute any of them.
-- The evidence function is SECURITY INVOKER. It does not add source-table grants or
-- policies. If existing row security can hide part of a required source, it raises
-- evidence_rls_incomplete instead of returning a partial snapshot.

BEGIN;

DO $guard$
BEGIN
  IF to_regprocedure('public.historical_inventory_value_object(jsonb)') IS NOT NULL
     OR to_regprocedure('public.historical_inventory_audit_details(jsonb)') IS NOT NULL
     OR to_regprocedure('public.historical_inventory_evidence(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'historical inventory report functions already exist'
      USING ERRCODE = '42723';
  END IF;
END
$guard$;

CREATE FUNCTION public.historical_inventory_value_object(p_object jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_object IS NULL THEN 'null'::jsonb
    WHEN jsonb_typeof(p_object) <> 'object' THEN NULL
    ELSE (
      SELECT COALESCE(jsonb_object_agg(
        entry.key,
        CASE
          WHEN entry.key = 'cost' AND jsonb_typeof(entry.value) = 'number' THEN to_jsonb(p_object->>'cost')
          ELSE entry.value
        END
      ), '{}'::jsonb)
      FROM jsonb_each(p_object) AS entry
      WHERE entry.key IN ('quantity', 'cost', 'name', 'barcode')
    )
  END;
$$;

CREATE FUNCTION public.historical_inventory_audit_details(p_details jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SECURITY INVOKER
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_details IS NULL OR jsonb_typeof(p_details) <> 'object' THEN '{}'::jsonb
    ELSE (
      SELECT COALESCE(jsonb_object_agg(projected.key, projected.value), '{}'::jsonb)
      FROM (
        SELECT entry.key, entry.value
        FROM jsonb_each(p_details) AS entry
        WHERE entry.key IN ('quantity', 'quantity_before', 'quantity_after', 'name', 'product_name', 'barcode', 'inventory_action_id')
        UNION ALL
        SELECT 'cost',
          CASE
            WHEN jsonb_typeof(p_details->'cost') = 'number' THEN to_jsonb(p_details->>'cost')
            ELSE p_details->'cost'
          END
        WHERE p_details ? 'cost'
        UNION ALL
        SELECT 'old_values', public.historical_inventory_value_object(p_details->'old_values')
        WHERE p_details ? 'old_values'
        UNION ALL
        SELECT 'new_values', public.historical_inventory_value_object(p_details->'new_values')
        WHERE p_details ? 'new_values'
      ) AS projected
      WHERE projected.value IS NOT NULL
    )
  END;
$$;

CREATE FUNCTION public.historical_inventory_evidence(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public
AS $fn$
#variable_conflict use_variable
DECLARE
  v_name text;
  v_products jsonb;
  v_movements jsonb;
  v_audits jsonb;
  v_costs jsonb;
  v_sales jsonb;
  v_purchases jsonb;
  v_imports jsonb;
  v_limitations jsonb := '[]'::jsonb;
  v_purchase_cost boolean;
  v_owner boolean := false;
  v_admin boolean := false;
  v_found boolean := false;
  v_ready boolean;
  v_restrictive boolean;
  v_covered boolean;
  v_manage_ok boolean;
  v_relation text;
  v_expr text;
  v_deparen text;
  v_optional jsonb := '{}'::jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated' USING ERRCODE = '28000';
  END IF;
  IF to_regprocedure('public.is_business_member(uuid,uuid)') IS NULL
     OR to_regprocedure('public.can_access_business_analytics(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'authorization_unavailable' USING ERRCODE = '42501';
  END IF;
  IF public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'not_a_member' USING ERRCODE = '42501';
  END IF;

  IF to_regclass('public.business_users') IS NULL THEN
    RAISE EXCEPTION 'required_source_missing' USING ERRCODE = '42P01';
  END IF;
  SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
    INTO v_ready
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'business_users' AND c.relkind = 'r';
  SELECT EXISTS (
    SELECT 1
    FROM pg_policy pol
    JOIN pg_class c ON c.oid = pol.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'business_users'
      AND NOT pol.polpermissive
      AND pol.polcmd IN ('r', '*')
      AND EXISTS (
        SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
        WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
      )
  ) INTO v_restrictive;
  v_covered := false;
  IF COALESCE(v_ready, false) AND NOT COALESCE(v_restrictive, true) THEN
    FOR v_expr IN
      SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
      FROM pg_policy pol
      JOIN pg_class c ON c.oid = pol.polrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relname = 'business_users'
        AND pol.polpermissive
        AND pol.polcmd IN ('r', '*')
        AND EXISTS (
          SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
          WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
        )
    LOOP
      v_deparen := regexp_replace(v_expr, '[()]', '', 'g');
      IF position('user_id = auth.uid' IN v_deparen) > 0
         AND position('user_id = auth.uid and' IN v_deparen) = 0
         AND position('and user_id = auth.uid' IN v_deparen) = 0
         AND position(' not ' IN (' ' || v_deparen || ' ')) = 0
         AND position('status' IN v_deparen) = 0 THEN
        v_covered := true;
      END IF;
    END LOOP;
  END IF;
  IF NOT v_covered THEN
    RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = 'business_users';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.business_users
    WHERE business_id = p_business_id
      AND user_id = auth.uid()
      AND status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'revoked_membership' USING ERRCODE = '42501';
  END IF;
  IF public.can_access_business_analytics(p_business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'analytics_required' USING ERRCODE = '42501';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public' AND t.typname = 'user_role'
  ) THEN
    IF to_regprocedure('public.has_role_or_higher(user_role)') IS NOT NULL THEN
      BEGIN
        EXECUTE 'SELECT public.has_role_or_higher(''admin''::user_role)' INTO v_admin;
      EXCEPTION WHEN OTHERS THEN
        v_admin := false;
      END;
    END IF;
  END IF;
  v_admin := COALESCE(v_admin, false);

  IF to_regclass('public.businesses') IS NULL
     OR to_regclass('public.products') IS NULL
     OR to_regclass('public.inventory_actions') IS NULL
     OR to_regclass('public.audit_logs') IS NULL
     OR to_regclass('public.product_cost_events') IS NULL THEN
    RAISE EXCEPTION 'required_source_missing' USING ERRCODE = '42P01';
  END IF;

  SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
    INTO v_ready
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'businesses' AND c.relkind = 'r';
  SELECT EXISTS (
    SELECT 1
    FROM pg_policy pol
    JOIN pg_class c ON c.oid = pol.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'businesses'
      AND NOT pol.polpermissive
      AND pol.polcmd IN ('r', '*')
      AND EXISTS (
        SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
        WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
      )
  ) INTO v_restrictive;
  IF NOT COALESCE(v_ready, false) OR COALESCE(v_restrictive, true) THEN
    RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = 'businesses';
  END IF;
  SELECT b.name, b.owner_id = auth.uid()
    INTO v_name, v_owner
  FROM public.businesses b
  WHERE b.id = p_business_id;
  v_found := FOUND;
  v_owner := COALESCE(v_owner, false);
  v_covered := false;
  FOR v_expr IN
    SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
    FROM pg_policy pol
    JOIN pg_class c ON c.oid = pol.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'businesses'
      AND pol.polpermissive
      AND pol.polcmd IN ('r', '*')
      AND EXISTS (
        SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
        WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
      )
  LOOP
    IF v_found AND (
      v_expr = 'true'
      OR v_expr ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
      OR (v_owner AND v_expr ~ '^\(?owner_id = auth\.uid\(\)\)?$')
      OR (v_admin AND v_expr ~ '^has_role_or_higher\(''admin''::[a-z_]+\)$')
    ) THEN
      v_covered := true;
    END IF;
  END LOOP;
  IF NOT v_covered THEN
    RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = 'businesses';
  END IF;

  FOREACH v_relation IN ARRAY ARRAY['products', 'inventory_actions', 'product_cost_events', 'audit_logs']
  LOOP
    SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
      INTO v_ready
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = v_relation AND c.relkind = 'r';
    SELECT EXISTS (
      SELECT 1
      FROM pg_policy pol
      JOIN pg_class c ON c.oid = pol.polrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relname = v_relation
        AND NOT pol.polpermissive
        AND pol.polcmd IN ('r', '*')
        AND EXISTS (
          SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
          WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
        )
    ) INTO v_restrictive;
    v_covered := false;
    IF COALESCE(v_ready, false) AND NOT COALESCE(v_restrictive, true) THEN
      FOR v_expr IN
        SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
        FROM pg_policy pol
        JOIN pg_class c ON c.oid = pol.polrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relname = v_relation
          AND pol.polpermissive
          AND pol.polcmd IN ('r', '*')
          AND EXISTS (
            SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
            WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
          )
      LOOP
        IF v_expr = 'true'
           OR v_expr ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
           OR (v_owner AND v_expr ~ '^\(business_id in \( select (businesses\.)?id from businesses where \((businesses\.)?owner_id = auth\.uid\(\)\)\)\)$')
           OR (v_admin AND v_expr ~ '^has_role_or_higher\(''admin''::[a-z_]+\)$')
        THEN
          v_covered := true;
        END IF;
      END LOOP;
    END IF;
    IF NOT v_covered THEN
      RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = v_relation;
    END IF;
  END LOOP;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', p.id,
    'businessId', p.business_id,
    'name', p.name,
    'barcode', p.barcode,
    'quantity', p.quantity,
    'cost', CASE WHEN p.cost IS NULL THEN NULL ELSE to_jsonb(p.cost::text) END,
    'createdAt', p.created_at,
    'archivedAt', p.archived_at
  )), '[]'::jsonb)
  INTO v_products
  FROM public.products p
  WHERE p.business_id = p_business_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', m.id,
    'businessId', m.business_id,
    'productId', m.product_id,
    'actionType', m.action_type,
    'quantityChanged', m.quantity_changed,
    'quantityBefore', m.quantity_before,
    'quantityAfter', m.quantity_after,
    'occurredAt', m.timestamp,
    'reversesActionId', m.reverses_action_id,
    'purchaseUnitIls', CASE WHEN m.purchase_unit_ils IS NULL THEN NULL ELSE to_jsonb(m.purchase_unit_ils::text) END,
    'costSnapshotIls', CASE WHEN m.cost_snapshot_ils IS NULL THEN NULL ELSE to_jsonb(m.cost_snapshot_ils::text) END
  )), '[]'::jsonb)
  INTO v_movements
  FROM public.inventory_actions m
  WHERE m.business_id = p_business_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', a.id,
    'businessId', a.business_id,
    'productId', a.target_id,
    'actionType', a.action_type,
    'occurredAt', a.timestamp,
    'recordedAt', a.created_at,
    'details', public.historical_inventory_audit_details(a.details)
  )), '[]'::jsonb)
  INTO v_audits
  FROM public.audit_logs a
  WHERE a.business_id = p_business_id
    AND a.target_type = 'product';

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', c.id,
    'businessId', c.business_id,
    'productId', c.product_id,
    'previousCost', CASE WHEN c.previous_cost IS NULL THEN NULL ELSE to_jsonb(c.previous_cost::text) END,
    'newCost', CASE WHEN c.new_cost IS NULL THEN NULL ELSE to_jsonb(c.new_cost::text) END,
    'recordedAt', c.recorded_at,
    'evidenceKind', c.evidence_kind,
    'source', c.source
  )), '[]'::jsonb)
  INTO v_costs
  FROM public.product_cost_events c
  WHERE c.business_id = p_business_id;

  FOREACH v_relation IN ARRAY ARRAY['sale_lines', 'purchase_receipt_lines', 'import_receipt_items']
  LOOP
    v_covered := false;
    IF to_regclass('public.' || v_relation) IS NOT NULL THEN
      SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
        INTO v_ready
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relname = v_relation AND c.relkind = 'r';
      SELECT EXISTS (
        SELECT 1
        FROM pg_policy pol
        JOIN pg_class c ON c.oid = pol.polrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relname = v_relation
          AND NOT pol.polpermissive
          AND pol.polcmd IN ('r', '*')
          AND EXISTS (
            SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
            WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
          )
      ) INTO v_restrictive;
      IF COALESCE(v_ready, false) AND NOT COALESCE(v_restrictive, true) THEN
        FOR v_expr IN
          SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
          FROM pg_policy pol
          JOIN pg_class c ON c.oid = pol.polrelid
          JOIN pg_namespace n ON n.oid = c.relnamespace
          WHERE n.nspname = 'public' AND c.relname = v_relation
            AND pol.polpermissive
            AND pol.polcmd IN ('r', '*')
            AND EXISTS (
              SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
              WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
            )
        LOOP
          v_manage_ok := false;
          IF v_expr ~ '^can_manage_business_imports\(business_id, auth\.uid\(\)\)$'
             AND to_regprocedure('public.can_manage_business_imports(uuid,uuid)') IS NOT NULL THEN
            BEGIN
              EXECUTE 'SELECT public.can_manage_business_imports($1, auth.uid())' INTO v_manage_ok USING p_business_id;
            EXCEPTION WHEN OTHERS THEN
              v_manage_ok := false;
            END;
          END IF;
          IF v_expr = 'true'
             OR v_expr ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
             OR (v_owner AND v_expr ~ '^\(business_id in \( select (businesses\.)?id from businesses where \((businesses\.)?owner_id = auth\.uid\(\)\)\)\)$')
             OR (v_admin AND v_expr ~ '^has_role_or_higher\(''admin''::[a-z_]+\)$')
             OR COALESCE(v_manage_ok, false)
          THEN
            v_covered := true;
          END IF;
        END LOOP;
      END IF;
    END IF;
    v_optional := v_optional || jsonb_build_object(v_relation, v_covered);
  END LOOP;

  IF to_regclass('public.sale_lines') IS NULL THEN
    v_sales := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('saleLines is absent. This source was not extracted.');
  ELSIF (v_optional->>'sale_lines') IS DISTINCT FROM 'true' THEN
    v_sales := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('saleLines was not extracted because row security does not expose the full business set.');
  ELSE
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', s.id,
      'businessId', s.business_id,
      'productId', s.product_id,
      'inventoryActionId', s.inventory_action_id,
      'quantity', s.quantity,
      'unitCostIls', CASE WHEN s.unit_cost_ils IS NULL THEN NULL ELSE to_jsonb(s.unit_cost_ils::text) END
    )), '[]'::jsonb)
    INTO v_sales
    FROM public.sale_lines s
    WHERE s.business_id = p_business_id;
  END IF;

  IF to_regclass('public.purchase_receipt_lines') IS NULL THEN
    v_purchases := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('purchaseReceiptLines is absent. This source was not extracted.');
  ELSE
    SELECT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'purchase_receipt_lines' AND column_name = 'actual_unit_cost'
    ) INTO v_purchase_cost;
    IF NOT v_purchase_cost THEN
      v_purchases := '[]'::jsonb;
      v_limitations := v_limitations || jsonb_build_array('purchaseReceiptLines is unavailable because required columns are missing: actual_unit_cost. This source was not extracted.');
    ELSIF (v_optional->>'purchase_receipt_lines') IS DISTINCT FROM 'true' THEN
      v_purchases := '[]'::jsonb;
      v_limitations := v_limitations || jsonb_build_array('purchaseReceiptLines was not extracted because row security does not expose the full business set.');
    ELSE
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'businessId', r.business_id,
        'productId', r.product_id,
        'quantity', r.quantity,
        'unitCostIls', CASE WHEN r.actual_unit_cost IS NULL THEN NULL ELSE to_jsonb(r.actual_unit_cost::text) END
      )), '[]'::jsonb)
      INTO v_purchases
      FROM public.purchase_receipt_lines r
      WHERE r.business_id = p_business_id;
    END IF;
  END IF;

  IF to_regclass('public.import_receipt_items') IS NULL THEN
    v_imports := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('importReceiptLines is absent. This source was not extracted.');
  ELSIF (v_optional->>'import_receipt_items') IS DISTINCT FROM 'true' THEN
    v_imports := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('importReceiptLines was not extracted because row security does not expose the full business set.');
  ELSE
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', i.id,
      'businessId', i.business_id,
      'productId', i.product_id,
      'inventoryActionId', i.inventory_action_id,
      'quantity', i.received_quantity
    )), '[]'::jsonb)
    INTO v_imports
    FROM public.import_receipt_items i
    WHERE i.business_id = p_business_id
      AND i.product_id IS NOT NULL;
    IF EXISTS (
      SELECT 1 FROM public.import_receipt_items i
      WHERE i.business_id = p_business_id AND i.product_id IS NULL
    ) THEN
      v_limitations := v_limitations || jsonb_build_array('importReceiptLines omitted rows with no product identity.');
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'businessId', p_business_id,
    'businessName', v_name,
    'snapshotTimestamp', transaction_timestamp(),
    'limitations', v_limitations,
    'products', v_products,
    'movements', v_movements,
    'audits', v_audits,
    'costEvents', v_costs,
    'saleLines', v_sales,
    'purchaseReceiptLines', v_purchases,
    'importReceiptLines', v_imports
  );
END;
$fn$;

REVOKE ALL ON FUNCTION public.historical_inventory_value_object(jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.historical_inventory_audit_details(jsonb) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.historical_inventory_evidence(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.historical_inventory_value_object(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.historical_inventory_audit_details(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.historical_inventory_evidence(uuid) TO authenticated;

COMMIT;
