CREATE OR REPLACE FUNCTION public.import_order_cost_summary(p_import_order_id uuid)
 RETURNS TABLE(lines integer, finalized_lines integer, estimated_total_ils numeric, final_total_ils numeric, effective_total_ils numeric, variance_ils numeric, variance_percent numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_business uuid;
BEGIN
  SELECT o.business_id INTO v_business FROM public.import_orders o WHERE o.id = p_import_order_id;
  IF v_business IS NULL OR NOT public.can_manage_business_imports(v_business, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH c AS (
    SELECT * FROM public.import_costs WHERE import_order_id = p_import_order_id
  ), t AS (
    SELECT count(*)::int AS lines,
           count(*) FILTER (WHERE final_amount IS NOT NULL)::int AS finalized_lines,
           COALESCE(sum(amount_ils), 0) AS est_total,
           COALESCE(sum(final_amount_ils), 0) AS fin_total,
           COALESCE(sum(effective_amount_ils), 0) AS eff_total
    FROM c
  )
  SELECT t.lines, t.finalized_lines, t.est_total, t.fin_total, t.eff_total,
         round(t.eff_total - t.est_total, 2),
         CASE WHEN t.est_total = 0 THEN NULL
              ELSE round((t.eff_total - t.est_total) / t.est_total * 100, 2) END
  FROM t;
END;
$function$
