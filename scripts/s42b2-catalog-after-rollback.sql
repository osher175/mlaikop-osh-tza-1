-- Confirms rollback removed the catalog and left operational data in place.

SELECT
  to_regclass('public.product_tire_specs') IS NOT NULL
  AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'product_tire_specs'
      AND column_name IN ('tire_model_id', 'verification_state', 'wet_grip_class')
  )
  AND (
    SELECT count(*)
    FROM pg_trigger
    WHERE NOT tgisinternal
      AND tgenabled = 'O'
      AND pg_get_triggerdef(oid) IN (
        'CREATE TRIGGER product_tire_specs_guard BEFORE INSERT OR UPDATE ON public.product_tire_specs FOR EACH ROW EXECUTE FUNCTION product_tire_specs_guard()',
        'CREATE TRIGGER product_tire_specs_guard_product_business BEFORE UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION product_tire_specs_on_product_change()',
        'CREATE TRIGGER product_tire_specs_invalidate_on_brand_change AFTER UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION product_tire_specs_on_product_change()'
      )
  ) = 3
  AND md5(replace(
    pg_get_functiondef('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure),
    E'\r\n',
    E'\n'
  )) = '93130f1ef30cdb5e60673e8a1d357b14'
  AND (
    SELECT proacl::text
    FROM pg_proc
    WHERE oid = 'public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure
  ) = '{postgres=X/postgres,authenticated=X/postgres}'
  AND to_regclass('public.product_tire_spec_events') IS NULL
  AND to_regclass('public.tire_models') IS NULL
  AND to_regclass('public.tire_model_aliases') IS NULL
  AND to_regclass('public.brand_aliases') IS NULL
  AND to_regclass('public.s42b2_catalog_tickets') IS NULL
  AND to_regclass('public.catalog_products_missing_performance') IS NULL
  AND to_regprocedure('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)') IS NULL
  AND to_regprocedure('public.catalog_normalize_name(text)') IS NULL
  AND to_regprocedure('public.catalog_set_product_manufacturer(uuid,uuid,uuid)') IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE NOT tgisinternal
      AND tgname IN (
        'products_s42b2_brand_guard',
        'brands_s42b2_name_guard'
      )
  )
  AND NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'products_s42b2_business_id_id_key'
  )
  AND NOT EXISTS (
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.s42b2_product_snapshot
    EXCEPT
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products
  )
  AND NOT EXISTS (
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products
    EXCEPT
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.s42b2_product_snapshot
  )
  AND NOT EXISTS (SELECT * FROM public.s42b2_sale_snapshot EXCEPT SELECT * FROM public.sale_lines)
  AND NOT EXISTS (SELECT * FROM public.s42b2_purchase_snapshot EXCEPT SELECT * FROM public.purchase_lines)
  AND NOT EXISTS (SELECT * FROM public.s42b2_inventory_snapshot EXCEPT SELECT * FROM public.inventory_actions)
  AND md5(replace(
    pg_get_functiondef('public.reports_aggregate(uuid,timestamp with time zone,timestamp with time zone)'::regprocedure),
    E'\r\n',
    E'\n'
  )) = (SELECT value FROM public.s42b2_meta WHERE name = 'reports_aggregate')
  AS catalog_removed_products_kept;
