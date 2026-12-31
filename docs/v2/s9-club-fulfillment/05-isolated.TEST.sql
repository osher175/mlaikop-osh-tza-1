-- Isolated S9 verification. Do not run on production.
-- Apply 06-isolated.FIXTURE.sql, allocation 02, S9 02, then 06-isolated.OVERLAY.sql.

DO $test$
DECLARE
  v_business uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_product uuid := '33333333-3333-3333-3333-333333333333';
  v_seller uuid := '50000000-0000-0000-0000-000000000001';
  v_inactive uuid := '50000000-0000-0000-0000-000000000099';
  v_spec jsonb := '{"section_width_mm":205,"aspect_ratio":55,"rim_diameter_in":16,"load_index":91,"speed_rating":"V"}';
  v_alloc jsonb;
  v_ready jsonb;
  v_sale jsonb;
  v_replay jsonb;
  v_status jsonb;
  v_list jsonb;
  v_qty integer;
  v_reserved integer;
  v_gross numeric;
  v_price numeric;
  v_count integer;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', '99999999-9999-9999-9999-999999999999', true);

  v_alloc := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000201', v_product, 4, 'physical',
    '20000000-0000-0000-0000-000000000201', v_spec, 1404
  );
  IF v_alloc->>'status' IS DISTINCT FROM 'allocated' THEN
    RAISE EXCEPTION 'allocation failed: %', v_alloc;
  END IF;

  BEGIN
    PERFORM public.fulfill_club_allocation_sale(
      v_business, (v_alloc->>'allocation_id')::uuid,
      '40000000-0000-0000-0000-000000000201', v_seller, 120400, 'unapproved'
    );
    RAISE EXCEPTION 'unapproved allocation must not fulfill';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 4 THEN
    RAISE EXCEPTION 'unapproved fulfillment changed stock';
  END IF;

  v_ready := public.club_mark_allocation_ready(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '60000000-0000-0000-0000-000000000201',
    '20000000-0000-0000-0000-000000000201',
    140400, 20000, 120400,
    '70000000-0000-0000-0000-000000000201',
    '2026-12-31T10:00:00Z',
    'Dana Club', 'Toyota Corolla', 'Club package'
  );
  IF v_ready->>'status' IS DISTINCT FROM 'ready' THEN
    RAISE EXCEPTION 'ready mark failed: %', v_ready;
  END IF;
  v_ready := public.club_mark_allocation_ready(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '60000000-0000-0000-0000-000000000201',
    '20000000-0000-0000-0000-000000000201',
    140400, 20000, 120400,
    '70000000-0000-0000-0000-000000000201',
    '2026-12-31T10:00:00Z',
    'Dana Club', 'Toyota Corolla', 'Club package'
  );
  IF COALESCE((v_ready->>'replayed')::boolean, false) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'ready mark must be idempotent';
  END IF;

  v_list := public.list_ready_club_allocations(v_business);
  IF jsonb_array_length(v_list) IS DISTINCT FROM 1
     OR (v_list->0->>'agreed_package_total_agorot')::integer IS DISTINCT FROM 140400
     OR (v_list->0->>'deposit_received_agorot')::integer IS DISTINCT FROM 20000
     OR (v_list->0->>'remaining_balance_agorot')::integer IS DISTINCT FROM 120400 THEN
    RAISE EXCEPTION 'ready list mismatch: %', v_list;
  END IF;
  IF v_list::text LIKE '%cost%' OR v_list::text LIKE '%profit%' THEN
    RAISE EXCEPTION 'ready list exposed cost or profit';
  END IF;

  BEGIN
    PERFORM public.fulfill_club_allocation_sale(
      v_business, (v_alloc->>'allocation_id')::uuid,
      '40000000-0000-0000-0000-000000000202', v_seller, 120000, 'wrong balance'
    );
    RAISE EXCEPTION 'mismatched remaining collection must fail';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    PERFORM public.fulfill_club_allocation_sale(
      v_business, (v_alloc->>'allocation_id')::uuid,
      '40000000-0000-0000-0000-000000000203', v_inactive, 120400, 'inactive seller'
    );
    RAISE EXCEPTION 'inactive seller must fail';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  UPDATE public.products SET price = NULL WHERE id = v_product;
  v_sale := public.fulfill_club_allocation_sale(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '40000000-0000-0000-0000-000000000201', v_seller, 120400, 'club fulfillment'
  );
  IF v_sale->>'status' IS DISTINCT FROM 'fulfilled'
     OR (v_sale->>'agreed_package_total_agorot')::integer IS DISTINCT FROM 140400
     OR (v_sale->>'deposit_received_agorot')::integer IS DISTINCT FROM 20000
     OR (v_sale->>'balance_received_agorot')::integer IS DISTINCT FROM 120400 THEN
    RAISE EXCEPTION 'fulfillment receipt mismatch: %', v_sale;
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 0 OR v_reserved IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'fulfillment must decrease physical and reserved stock together';
  END IF;
  SELECT revenue_gross_ils, catalog_unit_price_ils INTO v_gross, v_price
  FROM public.sale_transactions WHERE id = (v_sale->>'transaction_id')::uuid;
  IF v_gross IS DISTINCT FROM 1404 THEN
    RAISE EXCEPTION 'sale must record the agreed package total';
  END IF;
  SELECT price INTO v_price FROM public.products WHERE id = v_product;
  IF v_price IS NOT NULL THEN
    RAISE EXCEPTION 'fulfillment must not restore or overwrite catalog retail';
  END IF;

  v_replay := public.fulfill_club_allocation_sale(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '40000000-0000-0000-0000-000000000299', v_seller, 120400, 'retry'
  );
  IF COALESCE((v_replay->>'replayed')::boolean, false) IS DISTINCT FROM true
     OR v_replay->>'transaction_id' IS DISTINCT FROM v_sale->>'transaction_id' THEN
    RAISE EXCEPTION 'fulfillment retry created a second sale';
  END IF;
  SELECT COUNT(*) INTO v_count FROM public.sale_transactions WHERE business_id = v_business;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'duplicate sale recorded';
  END IF;
  SELECT COUNT(*) INTO v_count FROM public.club_allocation_settlements;
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'duplicate settlement recorded';
  END IF;

  v_status := public.club_allocation_fulfillment_status(v_business, (v_alloc->>'allocation_id')::uuid);
  IF v_status->>'status' IS DISTINCT FROM 'fulfilled'
     OR v_status->'settlement'->>'balance_received_agorot' IS DISTINCT FROM '120400' THEN
    RAISE EXCEPTION 'status receipt mismatch: %', v_status;
  END IF;
  IF v_status::text LIKE '%cost%' OR v_status::text LIKE '%profit%' THEN
    RAISE EXCEPTION 'status receipt exposed cost or profit';
  END IF;

  BEGIN
    PERFORM public.reverse_quick_sale(v_business, (v_sale->>'transaction_id')::uuid, false);
    RAISE EXCEPTION 'club sale reversal must be blocked';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  UPDATE public.products SET quantity = 4, quantity_reserved = 0, price = 390 WHERE id = v_product;
  v_alloc := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000202', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000202', v_spec, 780
  );
  PERFORM public.club_mark_allocation_ready(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '60000000-0000-0000-0000-000000000202',
    '20000000-0000-0000-0000-000000000202',
    78000, 78000, 0,
    '70000000-0000-0000-0000-000000000202',
    '2026-12-31T11:00:00Z',
    'Zero Balance', 'Mazda 3', 'Club package'
  );
  v_sale := public.fulfill_club_allocation_sale(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '40000000-0000-0000-0000-000000000204', v_seller, 0, 'zero balance'
  );
  IF (v_sale->>'balance_received_agorot')::integer IS DISTINCT FROM 0
     OR (v_sale->>'remaining_balance_agorot')::integer IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'zero remaining balance must settle without a fictional remainder';
  END IF;

  UPDATE public.products SET quantity = 4, quantity_reserved = 0, price = 390 WHERE id = v_product;
  v_alloc := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000203', v_product, 1, 'physical',
    '20000000-0000-0000-0000-000000000203', v_spec, 390
  );
  PERFORM public.club_release_inventory(
    v_business, (v_alloc->>'allocation_id')::uuid, '30000000-0000-0000-0000-000000000203'
  );
  BEGIN
    PERFORM public.club_mark_allocation_ready(
      v_business, (v_alloc->>'allocation_id')::uuid,
      '60000000-0000-0000-0000-000000000203',
      '20000000-0000-0000-0000-000000000203',
      39000, 0, 39000,
      '70000000-0000-0000-0000-000000000203',
      '2026-12-31T12:00:00Z',
      'Released', 'Kia', 'Club package'
    );
    -- released holds return rejected, not an exception
  END;
  v_ready := public.club_mark_allocation_ready(
    v_business, (v_alloc->>'allocation_id')::uuid,
    '60000000-0000-0000-0000-000000000203',
    '20000000-0000-0000-0000-000000000203',
    39000, 0, 39000,
    '70000000-0000-0000-0000-000000000203',
    '2026-12-31T12:00:00Z',
    'Released', 'Kia', 'Club package'
  );
  IF v_ready->>'status' IS DISTINCT FROM 'rejected' THEN
    RAISE EXCEPTION 'released allocation must not become ready';
  END IF;
  BEGIN
    PERFORM public.fulfill_club_allocation_sale(
      v_business, (v_alloc->>'allocation_id')::uuid,
      '40000000-0000-0000-0000-000000000205', v_seller, 39000, 'released'
    );
    RAISE EXCEPTION 'released allocation must not fulfill';
  EXCEPTION WHEN raise_exception THEN
    NULL;
  END;

  -- Ordinary catalog sale still works and cannot consume a reserved unit.
  UPDATE public.products SET quantity = 2, quantity_reserved = 0, price = 390 WHERE id = v_product;
  v_alloc := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000204', v_product, 1, 'physical',
    '20000000-0000-0000-0000-000000000204', v_spec, 390
  );
  BEGIN
    PERFORM public.complete_quick_sale(
      v_business, '40000000-0000-0000-0000-000000000206', v_seller, 'ordinary reserved',
      jsonb_build_array(jsonb_build_object(
        'product_id', v_product, 'quantity', 2, 'line_total_gross', 780, 'axle', 'single'
      ))
    );
    RAISE EXCEPTION 'ordinary sale consumed reserved stock';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  v_sale := public.complete_quick_sale(
    v_business, '40000000-0000-0000-0000-000000000207', v_seller, 'ordinary available',
    jsonb_build_array(jsonb_build_object(
      'product_id', v_product, 'quantity', 1, 'line_total_gross', 390, 'axle', 'single'
    ))
  );
  IF v_sale->>'transaction_id' IS NULL THEN
    RAISE EXCEPTION 'ordinary sale failed';
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 1 OR v_reserved IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'ordinary sale changed reserved stock';
  END IF;
END;
$test$;
