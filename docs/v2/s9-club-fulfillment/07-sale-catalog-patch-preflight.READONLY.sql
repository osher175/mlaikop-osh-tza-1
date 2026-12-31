-- READONLY. Follow-up preflight for the complete_quick_sale catalog-price patch.
-- Run only after the applied S9 package. No writes.

SELECT to_regclass('public.club_allocation_settlements') IS NOT NULL AS settlements_present,
       to_regprocedure('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)') IS NOT NULL AS fulfill_rpc,
       to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NOT NULL AS complete_quick_sale,
       pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)'::regprocedure)
         LIKE '%mlaiko.club_fulfillment_sale%' AS fulfill_sets_sale_guc,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
         LIKE '%mlaiko.club_fulfillment_sale%' AS sale_already_allows_missing_catalog_on_fulfill,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
         LIKE '%catalog price required%' AS sale_requires_catalog_price,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
         LIKE '%IF v_list IS NULL OR v_list <= 0 THEN%' AS sale_has_v_list_check,
       position(E'\r\n' in (
         SELECT p.prosrc
         FROM pg_proc p
         JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public'
           AND p.proname = 'complete_quick_sale'
           AND pg_get_function_identity_arguments(p.oid) = 'p_business_id uuid, p_idempotency_key uuid, p_salesperson_employee_id uuid, p_notes text, p_lines jsonb'
       )) > 0 AS sale_body_has_crlf;
