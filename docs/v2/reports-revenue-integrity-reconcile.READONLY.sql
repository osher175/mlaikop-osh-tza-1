-- Read-only reconciliation for צמיגי פאר.
-- Business ID: 0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f
-- Confirmed from the local HI.2 snapshot business record, not from this query.
-- Do not apply this file. Do not run it against production from the app workspace.
--
-- Both sides use the bounds below. The end is inclusive to the next second,
-- the same predicate as reports_aggregate.
-- Change date_from and date_to together. Do not leave either NULL.
-- A NULL bound cannot be passed to the function, so the observation is NOT_VERIFIED.
--
-- The SQL editor session does not satisfy can_access_business_analytics.
-- This query then returns NOT_VERIFIED and a null discrepancy.
-- It does not treat that as a zero difference.
-- Do not set JWT claims and do not impersonate a user.
-- To observe the function, run 01b-observe.READONLY.sql in a session that
-- already passes can_access_business_analytics for this business.
WITH bounds AS (
  SELECT
    '0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f'::uuid AS business_id,
    '2026-01-01 00:00:00+02'::timestamptz AS date_from,
    '2026-12-31 23:59:59+02'::timestamptz AS date_to
),
legacy AS (
  SELECT COALESCE(SUM(ia.sale_total_ils), 0) AS revenue
  FROM public.inventory_actions ia
  CROSS JOIN bounds b
  WHERE ia.business_id = b.business_id
    AND ia.action_type IN ('remove', 'sale')
    AND ia.sale_total_ils IS NOT NULL
    AND ia.is_reversal = false
    AND ia.reversed_at IS NULL
    AND ia.reference_type IS DISTINCT FROM 'sale_transaction'
    AND ia.timestamp >= b.date_from
    AND ia.timestamp < b.date_to + interval '1 second'
),
quick AS (
  SELECT COALESCE(SUM(l.line_revenue_gross_ils), 0) AS revenue
  FROM public.sale_lines l
  JOIN public.sale_transactions t
    ON t.id = l.transaction_id AND t.business_id = l.business_id
  CROSS JOIN bounds b
  WHERE l.business_id = b.business_id
    AND t.status = 'completed'
    AND t.reversed_at IS NULL
    AND t.sold_at >= b.date_from
    AND t.sold_at < b.date_to + interval '1 second'
),
reversed_sales AS (
  SELECT COUNT(*) AS row_count, COALESCE(SUM(l.line_revenue_gross_ils), 0) AS revenue
  FROM public.sale_lines l
  JOIN public.sale_transactions t
    ON t.id = l.transaction_id AND t.business_id = l.business_id
  CROSS JOIN bounds b
  WHERE l.business_id = b.business_id
    AND (t.reversed_at IS NOT NULL OR t.status = 'reversed')
    AND t.sold_at >= b.date_from
    AND t.sold_at < b.date_to + interval '1 second'
),
double_counted AS (
  SELECT COUNT(*) AS row_count, COALESCE(SUM(ia.sale_total_ils), 0) AS revenue
  FROM public.inventory_actions ia
  CROSS JOIN bounds b
  WHERE ia.business_id = b.business_id
    AND ia.reference_type = 'sale_transaction'
    AND ia.sale_total_ils IS NOT NULL
    AND ia.is_reversal = false
    AND ia.reversed_at IS NULL
    AND ia.timestamp >= b.date_from
    AND ia.timestamp < b.date_to + interval '1 second'
),
quick_cost AS (
  SELECT
    COALESCE(SUM(l.line_revenue_gross_ils) FILTER (WHERE l.unit_cost_ils IS NULL), 0) AS unknown_revenue,
    COALESCE(SUM(l.line_revenue_gross_ils) FILTER (WHERE l.unit_cost_ils IS NOT NULL), 0) AS known_revenue,
    COUNT(*) FILTER (WHERE l.unit_cost_ils = 0) AS explicit_zero_rows
  FROM public.sale_lines l
  JOIN public.sale_transactions t
    ON t.id = l.transaction_id AND t.business_id = l.business_id
  CROSS JOIN bounds b
  WHERE l.business_id = b.business_id
    AND t.status = 'completed'
    AND t.reversed_at IS NULL
    AND t.sold_at >= b.date_from
    AND t.sold_at < b.date_to + interval '1 second'
),
legacy_cost AS (
  SELECT
    COALESCE(SUM(ia.sale_total_ils) FILTER (
      WHERE ia.cost_snapshot_ils IS NULL
         OR (ia.reference_type IS DISTINCT FROM 'legacy_sale_request' AND ia.cost_snapshot_ils = 0)
    ), 0) AS unknown_revenue,
    COALESCE(SUM(ia.sale_total_ils) FILTER (
      WHERE (ia.reference_type = 'legacy_sale_request' AND ia.cost_snapshot_ils IS NOT NULL)
         OR ia.cost_snapshot_ils > 0
    ), 0) AS known_revenue,
    COUNT(*) FILTER (
      WHERE ia.reference_type = 'legacy_sale_request' AND ia.cost_snapshot_ils = 0
    ) AS explicit_zero_rows
  FROM public.inventory_actions ia
  CROSS JOIN bounds b
  WHERE ia.business_id = b.business_id
    AND ia.action_type IN ('remove', 'sale')
    AND ia.sale_total_ils IS NOT NULL
    AND ia.is_reversal = false
    AND ia.reversed_at IS NULL
    AND ia.reference_type IS DISTINCT FROM 'sale_transaction'
    AND ia.timestamp >= b.date_from
    AND ia.timestamp < b.date_to + interval '1 second'
),
gate AS (
  SELECT
    b.business_id,
    b.date_from,
    b.date_to,
    to_regprocedure('public.reports_aggregate(uuid,timestamptz,timestamptz)') AS reports_proc,
    to_regprocedure('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)') AS dimension_proc,
    b.date_from IS NOT NULL AND b.date_to IS NOT NULL AS window_ready,
    to_regprocedure('public.reports_aggregate(uuid,timestamptz,timestamptz)') IS NOT NULL AS function_ready,
    public.can_access_business_analytics(b.business_id, auth.uid()) IS TRUE AS authorized
  FROM bounds b
),
observed AS (
  SELECT CASE
    WHEN NOT (SELECT window_ready FROM gate)
      OR NOT (SELECT function_ready FROM gate)
      OR NOT (SELECT authorized FROM gate)
      THEN NULL
    ELSE (
      SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0)
      FROM jsonb_array_elements(
        (public.reports_aggregate(
          (SELECT business_id FROM gate),
          (SELECT date_from FROM gate),
          (SELECT date_to FROM gate)
        )->'timeline_breakdown')
      ) item
    )
  END AS revenue
)
SELECT jsonb_build_object(
  'business_id', (SELECT business_id FROM bounds),
  'date_from', (SELECT date_from FROM bounds),
  'date_to', (SELECT date_to FROM bounds),
  'observation_status', CASE
    WHEN (SELECT authorized FROM gate) AND (SELECT window_ready FROM gate) AND (SELECT function_ready FROM gate)
      THEN 'OBSERVED'
    ELSE 'NOT_VERIFIED'
  END,
  'observation_reason', CASE
    WHEN NOT (SELECT window_ready FROM gate) THEN 'date_window_required'
    WHEN NOT (SELECT function_ready FROM gate) THEN 'function_missing'
    WHEN NOT (SELECT authorized FROM gate) THEN 'authorization_denied'
    ELSE NULL
  END,
  'legacy_revenue', (SELECT revenue FROM legacy),
  'quick_sale_revenue', (SELECT revenue FROM quick),
  'expected_combined_revenue', (SELECT revenue FROM legacy) + (SELECT revenue FROM quick),
  'observed_reports_revenue', (SELECT revenue FROM observed),
  'revenue_discrepancy', CASE
    WHEN (SELECT authorized FROM gate) AND (SELECT window_ready FROM gate) AND (SELECT function_ready FROM gate)
      THEN ((SELECT revenue FROM legacy) + (SELECT revenue FROM quick)) - (SELECT revenue FROM observed)
    ELSE NULL
  END,
  'reversed_sales_excluded', jsonb_build_object(
    'rows', (SELECT row_count FROM reversed_sales),
    'revenue', (SELECT revenue FROM reversed_sales)
  ),
  'potential_double_counted_rows', jsonb_build_object(
    'rows', (SELECT row_count FROM double_counted),
    'revenue', (SELECT revenue FROM double_counted)
  ),
  'unknown_cost_coverage', jsonb_build_object(
    'unknown_revenue', (SELECT unknown_revenue FROM quick_cost) + (SELECT unknown_revenue FROM legacy_cost),
    'known_revenue', (SELECT known_revenue FROM quick_cost) + (SELECT known_revenue FROM legacy_cost),
    'explicit_zero_rows', (SELECT explicit_zero_rows FROM quick_cost) + (SELECT explicit_zero_rows FROM legacy_cost)
  ),
  'installed_function_fingerprints', jsonb_build_object(
    'reports_aggregate', CASE
      WHEN (SELECT reports_proc FROM gate) IS NULL THEN NULL
      ELSE md5(pg_get_functiondef((SELECT reports_proc FROM gate)))
    END,
    'get_top_sales_by_dimension', CASE
      WHEN (SELECT dimension_proc FROM gate) IS NULL THEN NULL
      ELSE md5(pg_get_functiondef((SELECT dimension_proc FROM gate)))
    END,
    'can_access_business_analytics', CASE
      WHEN to_regprocedure('public.can_access_business_analytics(uuid,uuid)') IS NULL THEN NULL
      ELSE md5(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure))
    END
  ),
  'effective_privileges', jsonb_build_object(
    'authenticated_execute', (SELECT reports_proc FROM gate) IS NOT NULL
      AND has_function_privilege('authenticated', (SELECT reports_proc FROM gate), 'EXECUTE')
      AND has_function_privilege('authenticated', (SELECT dimension_proc FROM gate), 'EXECUTE'),
    'service_role_execute', (SELECT reports_proc FROM gate) IS NOT NULL
      AND has_function_privilege('service_role', (SELECT reports_proc FROM gate), 'EXECUTE')
      AND has_function_privilege('service_role', (SELECT dimension_proc FROM gate), 'EXECUTE'),
    'anon_denied', (SELECT reports_proc FROM gate) IS NOT NULL
      AND NOT has_function_privilege('anon', (SELECT reports_proc FROM gate), 'EXECUTE')
      AND NOT has_function_privilege('anon', (SELECT dimension_proc FROM gate), 'EXECUTE'),
    'public_denied', (SELECT reports_proc FROM gate) IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM pg_proc p
        CROSS JOIN LATERAL aclexplode(p.proacl) AS acl
        WHERE p.oid IN ((SELECT reports_proc FROM gate), (SELECT dimension_proc FROM gate))
          AND acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
      )
      AND NOT EXISTS (
        SELECT 1 FROM pg_proc p
        WHERE p.oid IN ((SELECT reports_proc FROM gate), (SELECT dimension_proc FROM gate))
          AND p.proacl IS NULL
      )
  )
) AS result;
