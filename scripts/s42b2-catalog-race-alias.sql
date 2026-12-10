SELECT set_config('mlaiko.uid', 'abababab-abab-4aba-8aba-abababababab', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SET lock_timeout = '8s';
SELECT public.register_brand_alias(
  '11111111-1111-4111-8111-111111111111',
  'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
  'RaceX'
);
