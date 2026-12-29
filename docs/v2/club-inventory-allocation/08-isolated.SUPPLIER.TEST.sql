-- Isolated supplier-return coexistence. Do not run on production.
DO $coverage$
DECLARE
  v_business uuid := 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  v_product uuid := '11111111-1111-1111-1111-111111111111';
  v_supplier uuid := '77777777-7777-7777-7777-777777777777';
  v_spec jsonb := '{"section_width_mm":205,"aspect_ratio":55,"rim_diameter_in":16,"load_index":91,"speed_rating":"V"}';
  v_hold jsonb;
  v_alloc jsonb;
  v_block jsonb;
  v_release jsonb;
  v_qty integer;
  v_reserved integer;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', '99999999-9999-9999-9999-999999999999', true);

  v_hold := public.reserve_supplier_return(
    v_business, v_supplier, 'defect', NULL,
    jsonb_build_array(jsonb_build_object('product_id', v_product, 'quantity', 2, 'unit_cost', NULL)),
    '60000000-0000-0000-0000-000000000001'
  );
  IF COALESCE((v_hold->>'replayed')::boolean, false) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'supplier return reservation failed: %', v_hold;
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'supplier return must reserve without changing physical stock';
  END IF;

  v_alloc := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000021', v_product, 2, 'physical',
    '20000000-0000-0000-0000-000000000021', v_spec, 800
  );
  IF v_alloc->>'status' IS DISTINCT FROM 'allocated' THEN
    RAISE EXCEPTION 'club allocation should take remaining available units: %', v_alloc;
  END IF;

  v_block := public.club_allocate_inventory(
    v_business, '10000000-0000-0000-0000-000000000022', v_product, 1, 'physical',
    '20000000-0000-0000-0000-000000000022', v_spec, 400
  );
  IF v_block->>'status' IS DISTINCT FROM 'rejected' OR v_block->>'reason' IS DISTINCT FROM 'insufficient_stock' THEN
    RAISE EXCEPTION 'club allocation must not take supplier-return reserved units: %', v_block;
  END IF;

  v_release := public.release_supplier_return_reservation(v_business, (v_hold->>'reservation_id')::uuid);
  IF COALESCE((v_release->>'replayed')::boolean, true) IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'supplier return release failed: %', v_release;
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'supplier return release must restore only its own reserved units';
  END IF;

  v_release := public.club_release_inventory(
    v_business, (v_alloc->>'allocation_id')::uuid, '30000000-0000-0000-0000-000000000021'
  );
  IF v_release->>'status' IS DISTINCT FROM 'released' THEN
    RAISE EXCEPTION 'club release failed after supplier return release: %', v_release;
  END IF;
  SELECT quantity, quantity_reserved INTO v_qty, v_reserved FROM public.products WHERE id = v_product;
  IF v_qty IS DISTINCT FROM 4 OR v_reserved IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'both reservation types must be able to release cleanly';
  END IF;
END;
$coverage$;
