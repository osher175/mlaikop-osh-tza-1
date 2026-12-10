SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
BEGIN;
SELECT pg_advisory_xact_lock(
  hashtext('s42b2-product'),
  hashtext('15151515-1515-4151-8151-151515151515')
);
SELECT id
FROM public.products
WHERE id = '15151515-1515-4151-8151-151515151515'
FOR UPDATE;
SELECT product_id
FROM public.product_tire_specs
WHERE product_id = '15151515-1515-4151-8151-151515151515'
FOR UPDATE;
SELECT pg_sleep(3);
SELECT public.catalog_set_product_manufacturer(
  '11111111-1111-4111-8111-111111111111',
  '15151515-1515-4151-8151-151515151515',
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
);
COMMIT;
