-- READONLY. Follow-up verification. No writes.

SELECT
  pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
    LIKE '%mlaiko.club_fulfillment_sale%' AS sale_allows_missing_catalog_on_fulfill,
  pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
    LIKE '%mlaiko.club_fulfillment_list_unit%' AS sale_uses_fulfillment_list_unit,
  pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
    LIKE '%catalog price required%' AS sale_still_requires_catalog_price,
  pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
    LIKE '%current_setting(''mlaiko.club_fulfillment_sale'', true) IS DISTINCT FROM ''on''%' AS ordinary_sale_still_requires_catalog_price,
  pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)'::regprocedure)
    LIKE '%mlaiko.club_fulfillment_sale%' AS fulfill_sets_sale_guc;
