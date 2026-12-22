-- S1-B.3 read-only verification after an approved install.
-- Production installation and structural verification have already completed.
-- Catalog checks may run in SQL Editor.
-- Functional checks require an authorized tenant JWT. SQL Editor execution as
-- a superuser or dashboard role is not an authenticated application user.
-- Do not reinstall the six-argument function after a successful verification.

BEGIN;
SET TRANSACTION READ ONLY;

SELECT
  to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer)') IS NOT NULL AS keeps_five_arg_function,
  to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer,text[])') IS NOT NULL AS has_six_arg_function,
  (
    SELECT COUNT(*) = 2
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'inventory_products_page'
  ) AS exactly_two_overloads;

SELECT
  pg_get_function_arguments('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure) AS six_arg_signature,
  position('p_search_terms text[]' IN pg_get_function_arguments('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure)) > 0 AS search_terms_required,
  position('DEFAULT' IN pg_get_function_arguments('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure)) = 0 AS six_arg_has_no_defaults,
  pg_get_function_result('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure) = 'jsonb' AS returns_jsonb,
  pg_get_userbyid(p.proowner) AS six_arg_owner,
  p.prosecdef AS six_arg_security_definer,
  p.proconfig AS six_arg_config
FROM pg_proc p
WHERE p.oid = 'public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure;

SELECT
  pg_get_userbyid(five.proowner) = pg_get_userbyid(six.proowner) AS owners_match,
  five.prosecdef AND six.prosecdef AS both_security_definer,
  five.proconfig = six.proconfig AS search_path_matches
FROM pg_proc five
JOIN pg_proc six ON six.oid = 'public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure
WHERE five.oid = 'public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure;

SELECT
  has_function_privilege('anon', 'public.inventory_products_page(uuid,text,text,integer,integer)', 'EXECUTE') AS anon_can_execute_five_arg,
  has_function_privilege('anon', 'public.inventory_products_page(uuid,text,text,integer,integer,text[])', 'EXECUTE') AS anon_can_execute_six_arg,
  has_function_privilege('authenticated', 'public.inventory_products_page(uuid,text,text,integer,integer)', 'EXECUTE') AS authenticated_can_execute_five_arg,
  has_function_privilege('authenticated', 'public.inventory_products_page(uuid,text,text,integer,integer,text[])', 'EXECUTE') AS authenticated_can_execute_six_arg;

SELECT
  position('p.archived_at IS NULL' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure)) > 0 AS six_arg_excludes_archived,
  (
    length(pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure))
    - length(replace(pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure), 'p.archived_at IS NULL', ''))
  ) / length('p.archived_at IS NULL') = 2 AS six_arg_archive_exclusion_in_both_base_ctes,
  position('cardinality(p_search_terms)' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure)) > 0 AS raw_term_array_bounded_before_iteration,
  position('ORDER BY pg.created_at DESC NULLS LAST, pg.id DESC' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure)) > 0 AS explicit_result_order;

-- Conceptual matching only. This does not read production catalog rows.
WITH products(id, name, barcode, location) AS (
  VALUES
    ('match-formatted', 'Michelin 225/45R17 91V', '111', 'A1'),
    ('match-compact', 'Compact 2254517', NULL, NULL),
    ('other-size', 'Other 225/40R18', '2254018', 'B2'),
    ('barcode-contains', 'Other 225/40R18', '992254517001', 'B2'),
    ('exact-barcode', 'Numeric barcode product', '2254517', 'C3'),
    ('location-contains', 'Other 225/40R18', '2254018', '2254517')
), terms(term) AS (
  VALUES
    ('2254517'),
    ('225/45R17'),
    ('225-45-17'),
    ('225 45 17'),
    ('225/45r17'),
    ('225/45 R17')
)
SELECT
  p.id,
  EXISTS (
    SELECT 1
    FROM terms t
    WHERE p.name ILIKE '%' || t.term || '%'
       OR COALESCE(p.barcode, '') ILIKE '%' || t.term || '%'
       OR COALESCE(p.location, '') ILIKE '%' || t.term || '%'
  ) AS matched_by_equivalent_substrings
FROM products p
ORDER BY p.id;

-- Isolated archive regression fixture. Active and archived rows share the same size.
WITH products(id, name, barcode, location, archived_at, created_at) AS (
  VALUES
    ('active-compact', 'Compact 2254517', NULL, NULL, NULL, '2026-01-03'),
    ('active-formatted', 'Michelin 225/45R17 91V', '111', 'A1', NULL, '2026-01-02'),
    ('archived-formatted', 'Archived 225/45R17 91V', '222', 'Z9', '2026-01-08', '2026-01-09'),
    ('archived-compact', 'Archived 2254517', NULL, NULL, '2026-01-08', '2026-01-10'),
    ('active-other', 'Other 225/40R18', '2254018', 'B2', NULL, '2026-01-04')
), terms(term) AS (
  VALUES
    ('2254517'),
    ('225/45R17'),
    ('225-45-17'),
    ('225 45 17'),
    ('225/45r17'),
    ('225/45 R17')
), matched AS (
  SELECT p.*
  FROM products p
  WHERE p.archived_at IS NULL
    AND EXISTS (
      SELECT 1
      FROM terms t
      WHERE p.name ILIKE '%' || t.term || '%'
         OR COALESCE(p.barcode, '') ILIKE '%' || t.term || '%'
         OR COALESCE(p.location, '') ILIKE '%' || t.term || '%'
    )
)
SELECT
  (SELECT COUNT(*) FROM matched) AS active_match_total,
  (SELECT COUNT(*) FROM matched WHERE id LIKE 'archived-%') AS archived_rows_in_total,
  (
    SELECT jsonb_agg(id ORDER BY created_at DESC NULLS LAST, id DESC)
    FROM matched
  ) AS ordered_active_ids;

SELECT
  CASE
    WHEN auth.uid() IS NULL THEN 'SKIPPED: functional verification requires an authorized tenant JWT context'
    ELSE 'READY: auth.uid() is present; run the functional calls below in this same authorized session'
  END AS functional_context;

-- Run the following calls only when auth.uid() is present and the session is a
-- member or platform admin of the tenant being checked. Replace the UUID.
-- These calls are read-only. They must not be treated as passed when skipped.
--
-- SELECT public.inventory_products_page(
--   '00000000-0000-0000-0000-000000000000'::uuid,
--   NULL,
--   'all',
--   20,
--   0
-- ) AS five_arg_empty_search;
--
-- SELECT public.inventory_products_page(
--   '00000000-0000-0000-0000-000000000000'::uuid,
--   '2254517',
--   'all',
--   20,
--   0,
--   ARRAY['2254517', '225/45R17', '225-45-17', '225 45 17', '225/45r17', '225/45 R17']
-- ) AS six_arg_equivalent_search;
--
-- Duplicate prevention, count and pagination:
-- SELECT jsonb_array_length(result -> 'items') AS page_rows,
--        result ->> 'total' AS total,
--        (
--          SELECT COUNT(*) = COUNT(DISTINCT item ->> 'id')
--          FROM jsonb_array_elements(result -> 'items') AS item
--        ) AS page_ids_are_unique
-- FROM (
--   SELECT public.inventory_products_page(
--     '00000000-0000-0000-0000-000000000000'::uuid,
--     '2254517',
--     'all',
--     20,
--     0,
--     ARRAY['2254517', '225/45R17', '225-45-17', '225 45 17', '225/45r17', '225/45 R17']
--   ) AS result
-- ) q;

COMMIT;
