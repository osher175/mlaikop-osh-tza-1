-- Assertions for the disposable HI.1 database. A failed check raises.
\set ON_ERROR_STOP on

DO $$
BEGIN
  IF (SELECT COUNT(*) FROM public.product_cost_events WHERE evidence_kind = 'migration_baseline') <> 5 THEN
    RAISE EXCEPTION 'FAIL baseline count';
  END IF;
  IF (SELECT COUNT(*) FROM public.product_cost_events WHERE evidence_kind <> 'migration_baseline') <> 0 THEN
    RAISE EXCEPTION 'FAIL a non-baseline cost event was created at migration';
  END IF;
  IF (SELECT new_cost FROM public.product_cost_events WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 10 THEN
    RAISE EXCEPTION 'FAIL baseline cost';
  END IF;
  IF (SELECT new_cost FROM public.product_cost_events WHERE product_id = '41000000-0000-0000-0000-000000000041') <> 0 THEN
    RAISE EXCEPTION 'FAIL zero cost was stored as missing';
  END IF;
  IF (SELECT new_cost FROM public.product_cost_events WHERE product_id = '42000000-0000-0000-0000-000000000042') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL missing cost was stored as zero';
  END IF;
  IF (SELECT source FROM public.product_cost_events WHERE product_id = '40000000-0000-0000-0000-000000000040') <> 'migration_baseline' THEN
    RAISE EXCEPTION 'FAIL baseline source';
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
BEGIN
  PERFORM public.archive_product('40000000-0000-0000-0000-000000000040', NULL);
  RAISE EXCEPTION 'FAIL positive stock was archived';
EXCEPTION WHEN SQLSTATE '23514' THEN
  IF SQLERRM NOT LIKE '%מלאי רשום%' THEN
    RAISE EXCEPTION 'FAIL positive archive explanation: %', SQLERRM;
  END IF;
END $$;

DO $$
BEGIN
  PERFORM public.archive_product('43000000-0000-0000-0000-000000000043', NULL);
  RAISE EXCEPTION 'FAIL negative stock was archived';
EXCEPTION WHEN SQLSTATE '23514' THEN
  IF SQLERRM NOT LIKE '%כמות שלילית%' THEN
    RAISE EXCEPTION 'FAIL negative archive explanation: %', SQLERRM;
  END IF;
END $$;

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
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 2
     OR (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 4
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 6 THEN
    RAISE EXCEPTION 'FAIL purchase quantity span';
  END IF;
  IF (SELECT purchase_unit_ils FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 12.50 THEN
    RAISE EXCEPTION 'FAIL purchase unit cost was not stored';
  END IF;
  IF (SELECT source FROM public.product_cost_events
      WHERE product_id = '40000000-0000-0000-0000-000000000040' AND evidence_kind = 'observed_change') <> 'inventory_purchase' THEN
    RAISE EXCEPTION 'FAIL cost source';
  END IF;
  IF (SELECT previous_cost FROM public.product_cost_events
      WHERE product_id = '40000000-0000-0000-0000-000000000040' AND evidence_kind = 'observed_change') <> 10
     OR (SELECT new_cost FROM public.product_cost_events
      WHERE product_id = '40000000-0000-0000-0000-000000000040' AND evidence_kind = 'observed_change') <> (65.0 / 6) THEN
    RAISE EXCEPTION 'FAIL cost evidence';
  END IF;
  IF (SELECT new_cost FROM public.product_cost_events
      WHERE product_id = '40000000-0000-0000-0000-000000000040' AND evidence_kind = 'migration_baseline') <> 10 THEN
    RAISE EXCEPTION 'FAIL later cost change rewrote the baseline';
  END IF;
  IF (SELECT reference_id FROM public.product_cost_events
      WHERE product_id = '40000000-0000-0000-0000-000000000040' AND evidence_kind = 'observed_change')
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
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> -1
     OR (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 6
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 5
     OR (SELECT cost_snapshot_ils FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 10 THEN
    RAISE EXCEPTION 'FAIL sale quantity span';
  END IF;
END $$;

DO $$
DECLARE
  v_actions integer;
BEGIN
  SELECT COUNT(*) INTO v_actions FROM public.inventory_actions WHERE product_id = '44000000-0000-0000-0000-000000000044';
  UPDATE public.products SET quantity = 2, updated_at = now() WHERE id = '44000000-0000-0000-0000-000000000044';
  IF (SELECT COUNT(*) FROM public.inventory_actions WHERE product_id = '44000000-0000-0000-0000-000000000044') <> v_actions THEN
    RAISE EXCEPTION 'FAIL direct quantity edit created a movement';
  END IF;
  IF (SELECT details->>'quantity_before' FROM public.audit_logs WHERE action_type = 'product_updated' ORDER BY timestamp DESC LIMIT 1) <> '3'
     OR (SELECT details->>'quantity_after' FROM public.audit_logs WHERE action_type = 'product_updated' ORDER BY timestamp DESC LIMIT 1) <> '2' THEN
    RAISE EXCEPTION 'FAIL direct quantity edit audit';
  END IF;
END $$;

DO $$
DECLARE
  v jsonb;
  v_before integer;
BEGIN
  SELECT COUNT(*) INTO v_before FROM public.inventory_actions;
  v := public.record_legacy_sale(
    p_business_id := '10000000-0000-0000-0000-000000000001',
    p_product_id := '44000000-0000-0000-0000-000000000044',
    p_quantity := 1,
    p_sale_total_ils := 40,
    p_idempotency_key := '61000000-0000-0000-0000-000000000061'
  );
  IF (SELECT COUNT(*) FROM public.inventory_actions) <> v_before + 1 THEN
    RAISE EXCEPTION 'FAIL legacy sale created a duplicate movement';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> -1
     OR (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 2
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 1
     OR (SELECT source FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 'legacy_sale' THEN
    RAISE EXCEPTION 'FAIL legacy sale span';
  END IF;
END $$;

DO $$
DECLARE
  v jsonb;
  v_action uuid;
BEGIN
  v := public.complete_quick_sale(
    p_business_id := '10000000-0000-0000-0000-000000000001',
    p_idempotency_key := '62000000-0000-0000-0000-000000000062',
    p_salesperson_employee_id := '51000000-0000-0000-0000-000000000051',
    p_notes := NULL,
    p_lines := '[{"product_id":"44000000-0000-0000-0000-000000000044","quantity":1,"unit_price_gross":40,"list_unit_gross":40,"axle":"single"}]'::jsonb
  );
  SELECT inventory_action_id INTO v_action
  FROM public.sale_lines
  WHERE transaction_id = (v->>'transaction_id')::uuid;
  IF (SELECT COUNT(*) FROM public.inventory_actions WHERE reference_id = (v->>'transaction_id')::uuid AND is_reversal = false) <> 1 THEN
    RAISE EXCEPTION 'FAIL quick sale movement count';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = v_action) <> -1
     OR (SELECT quantity_before FROM public.inventory_actions WHERE id = v_action) <> 1
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = v_action) <> 0
     OR (SELECT reference_type FROM public.inventory_actions WHERE id = v_action) <> 'sale_transaction' THEN
    RAISE EXCEPTION 'FAIL quick sale span';
  END IF;
  PERFORM public.reverse_quick_sale(
    '10000000-0000-0000-0000-000000000001',
    (v->>'transaction_id')::uuid
  );
  IF (SELECT quantity FROM public.products WHERE id = '44000000-0000-0000-0000-000000000044') <> 1 THEN
    RAISE EXCEPTION 'FAIL quick sale reversal quantity';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions
      WHERE reverses_action_id = v_action) <> 1
     OR (SELECT quantity_before FROM public.inventory_actions WHERE reverses_action_id = v_action) <> 0
     OR (SELECT quantity_after FROM public.inventory_actions WHERE reverses_action_id = v_action) <> 1 THEN
    RAISE EXCEPTION 'FAIL quick sale reversal span';
  END IF;
END $$;

DO $$
DECLARE
  v jsonb;
  v_sale uuid;
BEGIN
  SELECT id INTO v_sale
  FROM public.inventory_actions
  WHERE product_id = '40000000-0000-0000-0000-000000000040'
    AND action_type = 'remove'
    AND quantity_changed = -1;
  v := public.reverse_inventory_action(v_sale);
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE id = (v->>'reversal_id')::uuid) <> 1
     OR (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'reversal_id')::uuid) <> 5
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'reversal_id')::uuid) <> 6
     OR (SELECT reverses_action_id FROM public.inventory_actions WHERE id = (v->>'reversal_id')::uuid) <> v_sale THEN
    RAISE EXCEPTION 'FAIL reversal span';
  END IF;
END $$;

INSERT INTO public.inventory_actions (
  business_id, user_id, product_id, action_type, quantity_changed, is_reversal, reference_meta
) VALUES (
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '40000000-0000-0000-0000-000000000040',
  'return', -1, false,
  jsonb_build_object('stock_before', 6, 'stock_after', 5)
);

INSERT INTO public.inventory_actions (
  business_id, user_id, product_id, action_type, quantity_changed, is_reversal, reference_meta
) VALUES (
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '40000000-0000-0000-0000-000000000040',
  'return', 1, false,
  jsonb_build_object('stock_before', 5, 'stock_after', 6, 'disposition', 'restock')
);

DO $$
BEGIN
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed < 0) <> -1
     OR (SELECT quantity_before FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed < 0) <> 6
     OR (SELECT quantity_after FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed < 0) <> 5 THEN
    RAISE EXCEPTION 'FAIL supplier return span';
  END IF;
  IF (SELECT quantity_changed FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed > 0) <> 1
     OR (SELECT quantity_after FROM public.inventory_actions WHERE action_type = 'return' AND quantity_changed > 0) <> 6 THEN
    RAISE EXCEPTION 'FAIL customer return span';
  END IF;
END $$;

CREATE TABLE public.purchase_orders (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  status text NOT NULL
);
CREATE TABLE public.purchase_order_lines (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  purchase_order_id uuid NOT NULL,
  product_id uuid,
  ordered_qty integer NOT NULL,
  received_qty integer NOT NULL
);
INSERT INTO public.purchase_orders (id, business_id, status) VALUES
  ('70000000-0000-0000-0000-000000000070', '10000000-0000-0000-0000-000000000001', 'awaiting_receipt');
INSERT INTO public.purchase_order_lines (id, business_id, purchase_order_id, product_id, ordered_qty, received_qty) VALUES
  ('71000000-0000-0000-0000-000000000071', '10000000-0000-0000-0000-000000000001',
   '70000000-0000-0000-0000-000000000070', '41000000-0000-0000-0000-000000000041', 4, 1);

DO $$
BEGIN
  PERFORM public.archive_product('41000000-0000-0000-0000-000000000041', NULL);
  RAISE EXCEPTION 'FAIL open purchase was archived';
EXCEPTION WHEN SQLSTATE '23514' THEN
  IF SQLERRM NOT LIKE '%הזמנת רכש%' THEN
    RAISE EXCEPTION 'FAIL purchase commitment explanation: %', SQLERRM;
  END IF;
END $$;

UPDATE public.purchase_orders SET status = 'cancelled' WHERE id = '70000000-0000-0000-0000-000000000070';

DO $$
DECLARE
  v jsonb;
BEGIN
  v := public.archive_product('41000000-0000-0000-0000-000000000041', 'zero stock');
  IF (v->>'quantity')::integer <> 0 OR (v->>'quantity_written_off')::boolean THEN
    RAISE EXCEPTION 'FAIL zero archive wrote off quantity';
  END IF;
  IF (SELECT id FROM public.products WHERE name = 'Zero cost tire') <> '41000000-0000-0000-0000-000000000041' THEN
    RAISE EXCEPTION 'FAIL archive replaced the product id';
  END IF;
  IF (SELECT action_type FROM public.audit_logs WHERE action_type = 'product_archived' LIMIT 1) <> 'product_archived' THEN
    RAISE EXCEPTION 'FAIL archive audit';
  END IF;
END $$;

CREATE TABLE public.inventory_reservations (
  business_id uuid,
  product_id uuid,
  remaining_quantity numeric
);

DO $$
BEGIN
  PERFORM public.archive_product('42000000-0000-0000-0000-000000000042', NULL);
  RAISE EXCEPTION 'FAIL incomplete reservations were ignored';
EXCEPTION WHEN SQLSTATE '55000' THEN
  NULL;
END $$;

DROP TABLE public.inventory_reservations;
CREATE TABLE public.inventory_reservations (
  id uuid PRIMARY KEY,
  business_id uuid,
  product_id uuid,
  remaining_quantity integer
);
INSERT INTO public.inventory_reservations (id, business_id, product_id, remaining_quantity) VALUES
  ('72000000-0000-0000-0000-000000000072', '10000000-0000-0000-0000-000000000001',
   '42000000-0000-0000-0000-000000000042', 2);

DO $$
BEGIN
  PERFORM public.archive_product('42000000-0000-0000-0000-000000000042', NULL);
  RAISE EXCEPTION 'FAIL reserved stock was archived';
EXCEPTION WHEN SQLSTATE '23514' THEN
  IF SQLERRM NOT LIKE '%שריון%' THEN
    RAISE EXCEPTION 'FAIL reservation explanation: %', SQLERRM;
  END IF;
END $$;

UPDATE public.inventory_reservations SET remaining_quantity = 0 WHERE id = '72000000-0000-0000-0000-000000000072';
SELECT public.archive_product('42000000-0000-0000-0000-000000000042', NULL);

CREATE TABLE public.import_order_items (
  id uuid PRIMARY KEY,
  business_id uuid,
  product_id uuid,
  item_status text,
  ordered_quantity integer,
  received_quantity integer,
  not_arriving_quantity integer
);

INSERT INTO public.products (
  id, business_id, name, quantity, cost, price, created_by
) VALUES (
  '46000000-0000-0000-0000-000000000046',
  '10000000-0000-0000-0000-000000000001',
  'Imported later', 0, 4, 12, '11000000-0000-0000-0000-000000000011'
);

DO $$
BEGIN
  IF (SELECT COUNT(*) FROM public.product_cost_events
      WHERE product_id = '46000000-0000-0000-0000-000000000046' AND evidence_kind = 'migration_baseline') <> 0 THEN
    RAISE EXCEPTION 'FAIL a later product received a migration baseline';
  END IF;
  IF (SELECT source FROM public.product_cost_events WHERE product_id = '46000000-0000-0000-0000-000000000046') <> 'product_created'
     OR (SELECT new_cost FROM public.product_cost_events WHERE product_id = '46000000-0000-0000-0000-000000000046') <> 4 THEN
    RAISE EXCEPTION 'FAIL created cost evidence';
  END IF;
  IF (SELECT details->>'quantity_after' FROM public.audit_logs WHERE action_type = 'product_created' AND target_id = '46000000-0000-0000-0000-000000000046') <> '0' THEN
    RAISE EXCEPTION 'FAIL created quantity evidence';
  END IF;
END $$;

INSERT INTO public.import_order_items (
  id, business_id, product_id, item_status, ordered_quantity, received_quantity, not_arriving_quantity
) VALUES (
  '73000000-0000-0000-0000-000000000073',
  '10000000-0000-0000-0000-000000000001',
  '46000000-0000-0000-0000-000000000046',
  'open', 3, 1, 0
);

DO $$
BEGIN
  PERFORM public.archive_product('46000000-0000-0000-0000-000000000046', NULL);
  RAISE EXCEPTION 'FAIL open import was archived';
EXCEPTION WHEN SQLSTATE '23514' THEN
  IF SQLERRM NOT LIKE '%הזמנת יבוא%' THEN
    RAISE EXCEPTION 'FAIL import commitment explanation: %', SQLERRM;
  END IF;
END $$;

UPDATE public.import_order_items SET item_status = 'received' WHERE id = '73000000-0000-0000-0000-000000000073';
SELECT public.archive_product('46000000-0000-0000-0000-000000000046', NULL);

DO $$
BEGIN
  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed, is_reversal
  ) VALUES (
    '10000000-0000-0000-0000-000000000001',
    '11000000-0000-0000-0000-000000000011',
    '41000000-0000-0000-0000-000000000041',
    'return', 1, false
  );
  RAISE EXCEPTION 'FAIL archived product accepted a quantity change';
EXCEPTION WHEN SQLSTATE '23514' THEN
  NULL;
END $$;

INSERT INTO public.inventory_actions (
  business_id, user_id, product_id, action_type, quantity_changed, is_reversal, reference_meta
) VALUES (
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '41000000-0000-0000-0000-000000000041',
  'return', 0, false,
  jsonb_build_object('stock_before', 0, 'stock_after', 0, 'disposition', 'damaged')
);

DO $$
BEGIN
  UPDATE public.products SET quantity = 1 WHERE id = '41000000-0000-0000-0000-000000000041';
  RAISE EXCEPTION 'FAIL archived quantity was edited';
EXCEPTION WHEN SQLSTATE '23514' THEN
  NULL;
END $$;

DO $$
DECLARE
  v jsonb;
BEGIN
  PERFORM public.archive_product('44000000-0000-0000-0000-000000000044', NULL);
  RAISE EXCEPTION 'FAIL product with restored stock was archived';
EXCEPTION WHEN SQLSTATE '23514' THEN
  NULL;
END $$;

DO $$
DECLARE
  v jsonb;
BEGIN
  v := public.execute_inventory_transaction(
    p_business_id := '10000000-0000-0000-0000-000000000001',
    p_user_id := '11000000-0000-0000-0000-000000000011',
    p_product_id := '44000000-0000-0000-0000-000000000044',
    p_action_type := 'adjust',
    p_quantity_changed := -1
  );
  IF (SELECT quantity_before FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 1
     OR (SELECT quantity_after FROM public.inventory_actions WHERE id = (v->>'action_id')::uuid) <> 0 THEN
    RAISE EXCEPTION 'FAIL adjustment span';
  END IF;
  PERFORM public.archive_product('44000000-0000-0000-0000-000000000044', NULL);
END $$;

DO $$
BEGIN
  IF (public.inventory_products_page('10000000-0000-0000-0000-000000000001', NULL, 'all', 50, 0)::text)
       LIKE '%41000000-0000-0000-0000-000000000041%' THEN
    RAISE EXCEPTION 'FAIL archived product remains in the active page';
  END IF;
  IF (public.inventory_stock_counts('10000000-0000-0000-0000-000000000001')->>'totalUnits')::numeric
       <> (SELECT COALESCE(SUM(GREATEST(quantity, 0)), 0) FROM public.products
           WHERE business_id = '10000000-0000-0000-0000-000000000001' AND archived_at IS NULL) THEN
    RAISE EXCEPTION 'FAIL active counts include archived quantity';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.inventory_actions
    WHERE quantity_before IS NOT NULL
      AND quantity_after IS DISTINCT FROM quantity_before + quantity_changed
  ) THEN
    RAISE EXCEPTION 'FAIL a span does not match its signed delta';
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
