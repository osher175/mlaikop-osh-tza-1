BEGIN;
LOCK TABLE public.brand_aliases IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.tire_models IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.tire_model_aliases IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.product_tire_specs IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.product_tire_spec_events IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE public.s42b2_catalog_tickets IN SHARE ROW EXCLUSIVE MODE;
SELECT pg_sleep(3);
SELECT
  (SELECT count(*) FROM public.brand_aliases) = 0
  AND (SELECT count(*) FROM public.tire_models) = 0
  AND (SELECT count(*) FROM public.tire_model_aliases) = 0
  AND (SELECT count(*) FROM public.product_tire_specs) = 0
  AND (SELECT count(*) FROM public.product_tire_spec_events) = 0
  AS still_empty;
COMMIT;
