SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SET lock_timeout = '8s';
UPDATE public.product_tire_specs
SET tire_model_id = (
  SELECT id
  FROM public.tire_models
  WHERE brand_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
    AND model_name = 'Pilot Sport 5'
)
WHERE product_id = '15151515-1515-4151-8151-151515151515';
