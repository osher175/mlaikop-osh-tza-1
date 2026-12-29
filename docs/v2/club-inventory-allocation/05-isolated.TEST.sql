-- Isolated verification. Do not run on production.
-- Apply 06-isolated.FIXTURE.sql and 02-migration.UNAPPLIED.sql first.

DO $test$
DECLARE
  v_business uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_other uuid := 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  v_product uuid := '11111111-1111-1111-1111-111111111111';
  v_package uuid := '33333333-3333-3333-3333-333333333333';
  v_spec jsonb := '{"section_width_mm":205,"aspect_ratio":55,"rim_diameter_in":16,"load_index":91,"speed_rating":"V"}';
  v_first jsonb;
  v_replay jsonb;
  v_second jsonb;
  v_cross jsonb;
  v_conflict jsonb;
  v_release jsonb;
  v_sale jsonb;
  v_qty integer;
  v_reserved integer;
  v_available integer;
  v_status text;
  v_price numeric;
  v_gross numeric;
  v_net numeric;
  v_vat numeric;
  v_cost numeric;
  v_catalog numeric;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', '99999999-9999-9999-9999-999999999999', true);

  v_available := public.club_available_to_reserve(v_business, v_product);
  IF v_available IS DISTINCT FROM 4 THEN
    RAISE EXCEPTION 'available_to_reserve should start at physical stock';
  END IF;

  v_first := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000001', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000001', v_spec, 800
  );
  IF v_first->>'status' IS DISTINCT FROM 'allocated' THEN
    RAISE EXCEPTION 'first allocation failed: %', v_first;
  END IF;

  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'allocation must reserve without changing physical stock';
  END IF;
  IF public.club_available_to_reserve(v_business, v_product) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'available_to_reserve must fall by the allocated quantity';
  END IF;

  v_replay := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000001', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000001', v_spec, 800
  );
  IF v_replay->>'allocation_id' IS DISTINCT FROM v_first->>'allocation_id'
     OR COALESCE((v_replay->>'replayed')::boolean, false) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'same idempotency key must return the same allocation';
  END IF;

  v_conflict := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000001', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000001', v_spec, 700
  );
  IF v_conflict->>'status' IS DISTINCT FROM 'rejected' OR v_conflict->>'reason' IS DISTINCT FROM 'idempotency_conflict' THEN
    RAISE EXCEPTION 'same idempotency key with a different payable amount must conflict';
  END IF;

  v_second := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000002', v_product, 4, 'physical',
    '20000000-0000-0000-0000-000000000002', v_spec, 1600
  );
  IF v_second->>'status' IS DISTINCT FROM 'rejected' OR v_second->>'reason' IS DISTINCT FROM 'insufficient_stock' THEN
    RAISE EXCEPTION 'a second key must not allocate the same units twice';
  END IF;

  v_cross := public.club_allocate_inventory(
    v_other, '10000000-0000-0000-0000-000000000003', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000003', v_spec, 800
  );
  IF v_cross->>'status' IS DISTINCT FROM 'rejected' OR v_cross->>'reason' IS DISTINCT FROM 'product_unavailable' THEN
    RAISE EXCEPTION 'allocation must stay inside the key business';
  END IF;

  v_cross := public.club_release_inventory(
    v_other, (v_first->>'allocation_id')::uuid, '30000000-0000-0000-0000-000000000099'
  );
  IF v_cross->>'status' IS DISTINCT FROM 'rejected' OR v_cross->>'reason' IS DISTINCT FROM 'allocation_not_found' THEN
    RAISE EXCEPTION 'cross-business release must be denied';
  END IF;

  BEGIN
    UPDATE public.products SET quantity = quantity - 3 WHERE id = v_product;
    RAISE EXCEPTION 'ordinary stock decrease consumed reserved units';
  EXCEPTION WHEN check_violation OR integrity_constraint_violation THEN
    NULL;
  END;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'failed sale must leave physical and reserved stock unchanged';
  END IF;

  BEGIN
    PERFORM public.complete_quick_sale(
      v_business,
      '40000000-0000-0000-0000-000000000099',
      '50000000-0000-0000-0000-000000000099',
      'normal sale',
      jsonb_build_array(jsonb_build_object('product_id', v_product, 'quantity', 3, 'line_total_gross', 1200, 'axle', 'single'))
    );
    RAISE EXCEPTION 'normal sale consumed reserved units';
  EXCEPTION WHEN check_violation OR integrity_constraint_violation THEN
    NULL;
  END;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'failed normal sale must leave physical and reserved stock unchanged';
  END IF;

  UPDATE public.products SET quantity = quantity - 2 WHERE id = v_product;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 2 OR v_reserved IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'available units may still be sold';
  END IF;
  UPDATE public.products SET quantity = quantity + 2 WHERE id = v_product;

  v_release := public.club_release_inventory(
    v_business, (v_first->>'allocation_id')::uuid, '30000000-0000-0000-0000-000000000001'
  );
  IF v_release->>'status' IS DISTINCT FROM 'released' THEN
    RAISE EXCEPTION 'release failed: %', v_release;
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'release must restore available stock without changing physical stock';
  END IF;

  v_release := public.club_release_inventory(
    v_business, (v_first->>'allocation_id')::uuid, '30000000-0000-0000-0000-000000000001'
  );
  IF COALESCE((v_release->>'replayed')::boolean, false) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'release must be idempotent';
  END IF;

  v_first := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000004', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000004', v_spec, 800
  );
  UPDATE public.products SET price = NULL WHERE id = v_product;
  BEGIN
    PERFORM public.fulfill_club_allocation_sale(
      v_business, (v_first->>'allocation_id')::uuid,
      '40000000-0000-0000-0000-000000000014',
      '50000000-0000-0000-0000-000000000014',
      'failed fulfillment'
    );
    RAISE EXCEPTION 'fulfillment should have failed without a catalog price';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  SELECT status INTO v_status FROM public.club_inventory_allocations WHERE id = (v_first->>'allocation_id')::uuid;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 2 OR v_status IS DISTINCT FROM 'allocated' THEN
    RAISE EXCEPTION 'failed fulfillment must leave stock and allocation unchanged';
  END IF;
  UPDATE public.products SET price = 400 WHERE id = v_product;

  v_sale := public.fulfill_club_allocation_sale(
    v_business, (v_first->>'allocation_id')::uuid,
    '40000000-0000-0000-0000-000000000001',
    '50000000-0000-0000-0000-000000000001',
    'club fulfillment'
  );
  IF v_sale->>'status' IS DISTINCT FROM 'fulfilled' THEN
    RAISE EXCEPTION 'fulfillment failed: %', v_sale;
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 2 OR v_reserved IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'fulfillment must decrease physical and reserved stock together';
  END IF;

  v_sale := public.fulfill_club_allocation_sale(
    v_business, (v_first->>'allocation_id')::uuid,
    '40000000-0000-0000-0000-000000000001',
    '50000000-0000-0000-0000-000000000001',
    'club fulfillment'
  );
  IF COALESCE((v_sale->>'replayed')::boolean, false) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'fulfillment must be idempotent';
  END IF;

  v_conflict := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000016', v_package, 4, 'physical',
    '20000000-0000-0000-0000-000000000016', v_spec, 1560.01
  );
  IF v_conflict->>'status' IS DISTINCT FROM 'rejected' OR v_conflict->>'reason' IS DISTINCT FROM 'invalid_request' THEN
    RAISE EXCEPTION 'agreed package total above catalog must be rejected';
  END IF;

  v_first := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000015', v_package, 4, 'physical',
    '20000000-0000-0000-0000-000000000015', v_spec, 1404
  );
  IF v_first->>'status' IS DISTINCT FROM 'allocated'
     OR (v_first->>'agreed_package_total_ils')::numeric IS DISTINCT FROM 1404 THEN
    RAISE EXCEPTION 'discounted package reservation failed: %', v_first;
  END IF;
  SELECT catalog_package_total_ils, agreed_package_total_ils
    INTO v_gross, v_price
  FROM public.club_inventory_allocations
  WHERE id = (v_first->>'allocation_id')::uuid;
  IF v_gross IS DISTINCT FROM 1560 OR v_price IS DISTINCT FROM 1404 THEN
    RAISE EXCEPTION 'reservation must persist catalog 1560 and agreed 1404';
  END IF;

  UPDATE public.products SET price = 410 WHERE id = v_package;
  v_sale := public.fulfill_club_allocation_sale(
    v_business, (v_first->>'allocation_id')::uuid,
    '40000000-0000-0000-0000-000000000015',
    '50000000-0000-0000-0000-000000000015',
    'discounted club fulfillment'
  );
  IF v_sale->>'status' IS DISTINCT FROM 'fulfilled' THEN
    RAISE EXCEPTION 'discounted fulfillment failed: %', v_sale;
  END IF;
  SELECT revenue_gross_ils, revenue_net_ils, vat_amount_ils, cost_snapshot_ils, catalog_unit_price_ils
    INTO v_gross, v_net, v_vat, v_cost, v_catalog
  FROM public.sale_transactions
  WHERE id = (v_sale->>'transaction_id')::uuid;
  SELECT price INTO v_price FROM public.products WHERE id = v_package;
  IF v_gross IS DISTINCT FROM 1404 THEN
    RAISE EXCEPTION 'fulfillment must record the agreed 1404 package total';
  END IF;
  IF v_net IS DISTINCT FROM round(1404 / 1.18, 2) OR v_vat IS DISTINCT FROM 1404 - round(1404 / 1.18, 2) THEN
    RAISE EXCEPTION 'fulfillment must keep VAT on the agreed package total';
  END IF;
  IF v_cost IS DISTINCT FROM 800 THEN
    RAISE EXCEPTION 'fulfillment must snapshot cost from the reserved quantity';
  END IF;
  IF v_price IS DISTINCT FROM 410 THEN
    RAISE EXCEPTION 'fulfillment must not overwrite the catalog retail price';
  END IF;
  IF v_catalog IS DISTINCT FROM 410 THEN
    RAISE EXCEPTION 'sale list snapshot follows the live catalog price';
  END IF;
END;
$test$;
