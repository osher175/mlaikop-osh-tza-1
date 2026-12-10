BEGIN;
SELECT pg_advisory_xact_lock(
  hashtext('s42b2-mfr'),
  hashtext(public.catalog_normalize_name('RaceX'))
);
SELECT pg_sleep(3);
INSERT INTO public.brand_aliases (brand_id, alias_name)
VALUES ('dddddddd-dddd-4ddd-8ddd-dddddddddddd', 'RaceX');
COMMIT;
