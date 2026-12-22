-- S1-B.3 read-only preflight. Do not apply schema changes from this file.
-- Historical pre-install checks. Production already received the six-argument
-- overload through a manual SQL Editor install. Do not use this file to
-- justify a second installation.
-- Continue only when the five-argument function is present, no other
-- inventory_products_page overload exists, and the authorization helpers exist.

BEGIN;
SET TRANSACTION READ ONLY;

SELECT
  p.oid::regprocedure AS signature,
  pg_get_function_identity_arguments(p.oid) AS identity_arguments,
  pg_get_function_arguments(p.oid) AS full_arguments,
  pg_get_userbyid(p.proowner) AS owner,
  p.prosecdef AS security_definer,
  p.proconfig AS config,
  p.provolatile AS volatility,
  pg_get_function_result(p.oid) AS result_type,
  p.proacl AS acl
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'inventory_products_page'
ORDER BY p.oid;

SELECT
  to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer)') IS NOT NULL AS has_five_arg_function,
  to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer,text[])') IS NULL AS six_arg_absent,
  (
    SELECT COUNT(*) = 1
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'inventory_products_page'
  ) AS only_five_arg_overload,
  to_regprocedure('public.is_business_member(uuid,uuid)') IS NOT NULL AS has_membership_helper,
  to_regprocedure('public.has_role_or_higher(user_role,uuid)') IS NOT NULL AS has_admin_helper,
  pg_get_function_result('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure) = 'jsonb' AS returns_jsonb;

SELECT
  position('SECURITY DEFINER' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS security_definer,
  position('search_path' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS sets_search_path,
  position('is_business_member' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS membership_check,
  position('has_role_or_higher' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS admin_check,
  position('p.business_id = p_business_id' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS tenant_filter,
  position('ILIKE' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS literal_ilike,
  position('eff_threshold' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS stock_thresholds,
  position('created_at DESC NULLS LAST, id DESC' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS existing_order,
  position('product_categories' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS joined_categories,
  position('p.archived_at IS NULL' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 AS archive_exclusion,
  (
    length(pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure))
    - length(replace(pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure), 'p.archived_at IS NULL', ''))
  ) / length('p.archived_at IS NULL') = 2 AS archive_exclusion_in_both_base_ctes;

SELECT
  has_function_privilege('anon', 'public.inventory_products_page(uuid,text,text,integer,integer)', 'EXECUTE') AS anon_can_execute_five_arg,
  has_function_privilege('authenticated', 'public.inventory_products_page(uuid,text,text,integer,integer)', 'EXECUTE') AS authenticated_can_execute_five_arg,
  has_function_privilege('service_role', 'public.inventory_products_page(uuid,text,text,integer,integer)', 'EXECUTE') AS service_role_can_execute_five_arg;

COMMIT;
