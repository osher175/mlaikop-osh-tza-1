-- Assertions for the disposable HI.1 database. A failed check raises.
\set ON_ERROR_STOP on

DO $$
BEGIN
  IF (SELECT COUNT(*) FROM public.product_cost_events) <> 0 THEN
    RAISE EXCEPTION 'FAIL existing costs were backfilled';
  END IF;
  IF (SELECT quantity_before FROM public.inventory_actions WHERE id = '50000000-0000-0000-0000-000000000050') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL an existing movement was rewritten';
  END IF;
  IF (SELECT confdeltype FROM pg_constraint WHERE conname = 'inventory_actions_product_id_fkey') <> 'r' THEN
    RAISE EXCEPTION 'FAIL ledger foreign key is not RESTRICT';
  END IF;
END $$;

DO $$
BEGIN
  DELETE FROM public.products WHERE id = '40000000-0000-0000-0000-000000000040';
  RAISE EXCEPTION 'FAIL physical delete was allowed';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;

DO $$
BEGIN
  IF (SELECT COUNT(*) FROM public.products WHERE id = '40000000-0000-0000-0000-000000000040') <> 1 THEN
    RAISE EXCEPTION 'FAIL product identity was lost';
  END IF;
  IF (SELECT COUNT(*) FROM public.inventory_actions WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 1 THEN
    RAISE EXCEPTION 'FAIL historical movement was lost';
  END IF;
END $$;

SELECT set_config('request.jwt.claim.sub', '22000000-0000-0000-0000-000000000022', false);

DO $$
BEGIN
  PERFORM public.archive_product('40000000-0000-0000-0000-000000000040', NULL);
  RAISE EXCEPTION 'FAIL cross-business archive was allowed';
EXCEPTION WHEN SQLSTATE 'P0002' THEN
  NULL;
END $$;

SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);

DO $$
DECLARE
  v jsonb;
  v_before integer;
BEGIN
  SELECT COUNT(*) INTO v_before FROM public.inventory_actions;
  v := public.execute_inventory_transaction(
    p_business_id := '10000000-0000-0000-0000-000000000001',
    p_user_id := '11000000-0000-0000-0000-000000000011',
    p_product_id := '40000000-0000-0000-0000-000000000040',
    p_action_type := 'add',
    p_quantity_changed := 2,
    p_purchase_unit_ils := 12.50,
    p_purchase_total_ils := 25.00,
    p_reference_type := 'purchase_receipt',
    p_reference_id := '60000000-0000-0000-0000-000000000060'
  );
  IF (SELECT COUNT(*) FROM public.inventory_actions) <> v_before + 1 THEN
    RAISE EXCEPTION 'FAIL purchase created a duplicate movement';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 2 THEN
    RAISE EXCEPTION 'FAIL purchase delta was rewritten';
  END IF;
  IF (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 4
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 6 THEN
    RAISE EXCEPTION 'FAIL purchase quantity span';
  END IF;
  IF (SELECT purchase_unit_ils FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 12.50 THEN
    RAISE EXCEPTION 'FAIL purchase unit cost was not stored';
  END IF;
  IF (SELECT source FROM public.product_cost_events WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 'inventory_purchase' THEN
    RAISE EXCEPTION 'FAIL cost source';
  END IF;
  IF (SELECT previous_cost FROM public.product_cost_events WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 10
     OR (SELECT new_cost FROM public.product_cost_events WHERE product_id = '40000000-0000-0000-0000-000000000040') <> (65.0 / 6) THEN
    RAISE EXCEPTION 'FAIL cost evidence';
  END IF;
  IF (SELECT reference_id FROM public.product_cost_events WHERE product_id = '40000000-0000-0000-0000-000000000040')
       <> '60000000-0000-0000-0000-000000000060' THEN
    RAISE EXCEPTION 'FAIL cost reference';
  END IF;
  IF (SELECT details->>'inventory_action_id' FROM public.audit_logs
      WHERE action_type = 'product_updated' ORDER BY timestamp DESC LIMIT 1) <> v->>'action_id' THEN
    RAISE EXCEPTION 'FAIL audit is not correlated to the movement';
  END IF;
END $$;

DO $$
DECLARE
  v jsonb;
BEGIN
  v := public.execute_inventory_transaction(
    p_business_id := '10000000-0000-0000-0000-000000000001',
    p_user_id := '11000000-0000-0000-0000-000000000011',
    p_product_id := '40000000-0000-0000-0000-000000000040',
    p_action_type := 'remove',
    p_quantity_changed := -1,
    p_sale_total_ils := 30,
    p_cost_snapshot_ils := 10
  );
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> -1 THEN
    RAISE EXCEPTION 'FAIL sale sign was normalized';
  END IF;
  IF (SELECT cost_snapshot_ils FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 10 THEN
    RAISE EXCEPTION 'FAIL sale cost snapshot';
  END IF;
  IF (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 6
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 5 THEN
    RAISE EXCEPTION 'FAIL sale quantity span';
  END IF;
END $$;

SELECT public.archive_product('40000000-0000-0000-0000-000000000040', 'owner review');

DO $$
DECLARE
  v_page jsonb;
BEGIN
  IF (SELECT id FROM public.products WHERE name = 'Active tire') <> '40000000-0000-0000-0000-000000000040' THEN
    RAISE EXCEPTION 'FAIL archive replaced the product id';
  END IF;
  IF (SELECT quantity FROM public.products WHERE id = '40000000-0000-0000-0000-000000000040') <> 5 THEN
    RAISE EXCEPTION 'FAIL archive wrote off quantity';
  END IF;
  IF (SELECT COUNT(*) FROM public.inventory_actions WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 3 THEN
    RAISE EXCEPTION 'FAIL archive changed movement history';
  END IF;
  IF (SELECT action_type FROM public.audit_logs WHERE action_type = 'product_archived') <> 'product_archived' THEN
    RAISE EXCEPTION 'FAIL archive audit';
  END IF;
  IF (SELECT details->>'barcode' FROM public.audit_logs WHERE action_type = 'product_archived') <> 'ABC'
     OR (SELECT details->>'quantity' FROM public.audit_logs WHERE action_type = 'product_archived') <> '5'
     OR (SELECT details->>'brand_name' FROM public.audit_logs WHERE action_type = 'product_archived') <> 'Brand A' THEN
    RAISE EXCEPTION 'FAIL archive snapshot';
  END IF;
  v_page := public.inventory_products_page('10000000-0000-0000-0000-000000000001', NULL, 'all', 50, 0);
  IF v_page->>'total' <> '0' THEN
    RAISE EXCEPTION 'FAIL archived product remains in the active catalog';
  END IF;
  IF (public.inventory_stock_counts('10000000-0000-0000-0000-000000000001')->>'totalUnits')::numeric <> 0 THEN
    RAISE EXCEPTION 'FAIL archived units remain in active counts';
  END IF;
END $$;

DO $$
BEGIN
  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed, sale_total_ils, is_reversal
  ) VALUES (
    '10000000-0000-0000-0000-000000000001',
    '11000000-0000-0000-0000-000000000011',
    '40000000-0000-0000-0000-000000000040',
    'sale', -1, 20, false
  );
  RAISE EXCEPTION 'FAIL archived product was sold';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;

INSERT INTO public.inventory_actions (
  business_id, user_id, product_id, action_type, quantity_changed, is_reversal, reference_meta
) VALUES (
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '40000000-0000-0000-0000-000000000040',
  'return', -1, false,
  jsonb_build_object('stock_before', 5, 'stock_after', 4)
);

INSERT INTO public.inventory_actions (
  business_id, user_id, product_id, action_type, quantity_changed, is_reversal, reference_meta
) VALUES (
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '40000000-0000-0000-0000-000000000040',
  'return', 1, false,
  jsonb_build_object('stock_before', 4, 'stock_after', 5)
);

INSERT INTO public.inventory_actions (
  business_id, user_id, product_id, action_type, quantity_changed, sale_total_ils, is_reversal
) VALUES (
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '40000000-0000-0000-0000-000000000040',
  'sale', 1, 20, true
);

DO $$
BEGIN
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed < 0) <> -1 THEN
    RAISE EXCEPTION 'FAIL supplier return sign';
  END IF;
  IF (SELECT quantity_before FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed < 0) <> 5 THEN
    RAISE EXCEPTION 'FAIL supplier return span';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed > 0) <> 1 THEN
    RAISE EXCEPTION 'FAIL customer return sign';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE is_reversal) <> 1 THEN
    RAISE EXCEPTION 'FAIL reversal sign';
  END IF;
  IF (SELECT COUNT(*) FROM public.inventory_actions WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 6 THEN
    RAISE EXCEPTION 'FAIL an extra movement was created';
  END IF;
END $$;

DO $$
BEGIN
  UPDATE public.product_cost_events SET new_cost = 0;
  RAISE EXCEPTION 'FAIL cost evidence was modified';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;

DO $$
BEGIN
  IF has_function_privilege('anon', 'public.archive_product(uuid, text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL anonymous archive';
  END IF;
  IF has_table_privilege('authenticated', 'public.product_cost_events', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.product_cost_events', 'DELETE') THEN
    RAISE EXCEPTION 'FAIL cost evidence is writable by an application role';
  END IF;
END $$;

SELECT set_config('request.jwt.claim.sub', '22000000-0000-0000-0000-000000000022', false);

DO $$
BEGIN
  PERFORM public.execute_inventory_transaction(
    p_business_id := '10000000-0000-0000-0000-000000000001',
    p_user_id := '22000000-0000-0000-0000-000000000022',
    p_product_id := '40000000-0000-0000-0000-000000000040',
    p_action_type := 'adjust',
    p_quantity_changed := 1
  );
  RAISE EXCEPTION 'FAIL cross-business stock change';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;
