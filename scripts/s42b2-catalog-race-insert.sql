SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SET lock_timeout = '1s';
INSERT INTO public.product_tire_specs (
  product_id,
  business_id,
  width_mm,
  verification_state
)
VALUES (
  '15151515-1515-4151-8151-151515151515',
  '11111111-1111-4111-8111-111111111111',
  205,
  'unverified'
);
