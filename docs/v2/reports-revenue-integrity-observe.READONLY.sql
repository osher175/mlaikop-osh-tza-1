-- Authenticated read-only observation of reports_aggregate.
-- Same business and window as reports-revenue-integrity-reconcile.READONLY.sql.
-- Run this only in a session that already passes can_access_business_analytics
-- for this business. Do not set JWT claims. Do not impersonate a user.
-- If this session is not authorized, the result is NOT_VERIFIED.
-- The discrepancy against the independent total is calculated by the reconcile file,
-- not by this observation.
WITH bounds AS (
  SELECT
    '0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f'::uuid AS business_id,
    '2026-01-01 00:00:00+02'::timestamptz AS date_from,
    '2026-12-31 23:59:59+02'::timestamptz AS date_to
),
gate AS (
  SELECT
    b.business_id,
    b.date_from,
    b.date_to,
    to_regprocedure('public.reports_aggregate(uuid,timestamptz,timestamptz)') IS NOT NULL AS function_ready,
    b.date_from IS NOT NULL AND b.date_to IS NOT NULL AS window_ready,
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
  'observed_reports_revenue', (SELECT revenue FROM observed)
) AS result;
