-- READ ONLY. Run the whole script after docs/v2/purchase-order-allocation.UNAPPLIED.sql
-- has been applied and committed. Compare po4 and compare_later with the preflight result.
-- No test writes. No customer, user, or secret columns.

BEGIN READ ONLY;
SET LOCAL statement_timeout = '20s';

WITH expected_functions AS (
  SELECT * FROM (VALUES
    ('save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)'),
    ('post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)'),
    ('save_purchase_order_batch(uuid,uuid,boolean,uuid,date,date,text,text,jsonb)'),
    ('revise_purchase_order(uuid,uuid,integer,uuid,uuid,date,text,text,jsonb)'),
    ('cancel_purchase_order(uuid,uuid,integer,uuid,text)'),
    ('delete_purchase_order(uuid,uuid,integer,uuid,text)')
  ) AS expected(signature)
),
new_execute AS (
  SELECT * FROM (VALUES
    ('save_purchase_order_batch(uuid,uuid,boolean,uuid,date,date,text,text,jsonb)'),
    ('revise_purchase_order(uuid,uuid,integer,uuid,uuid,date,text,text,jsonb)'),
    ('cancel_purchase_order(uuid,uuid,integer,uuid,text)'),
    ('delete_purchase_order(uuid,uuid,integer,uuid,text)')
  ) AS expected(signature)
),
po4 AS (
  SELECT o.id, o.business_id, o.order_number, o.status, o.supplier_id, s.name AS supplier_name,
         o.version, o.expected_on, o.ordered_on, o.notes,
         o.split_from_order_id, o.split_from_order_number
  FROM public.purchase_orders o
  LEFT JOIN public.suppliers s ON s.id = o.supplier_id
  WHERE o.order_number = 'PO-4'
),
po4_lines AS (
  SELECT l.purchase_order_id, l.id AS line_id, l.product_id, l.brand, l.model, l.size_label,
         l.ordered_qty, l.received_qty, l.agreed_unit_cost
  FROM public.purchase_order_lines l
  JOIN po4 o ON o.id = l.purchase_order_id
),
checks AS (
  SELECT 'transaction_read_only' AS id,
         'The verification transaction cannot write.' AS requirement,
         CASE WHEN current_setting('transaction_read_only') = 'on' THEN 'PASS' ELSE 'FAIL' END AS result,
         current_setting('transaction_read_only') AS evidence
  UNION ALL
  SELECT 'required_functions',
         'The deployed save and receipt functions and the four allocation functions exist.',
         CASE WHEN bool_and(to_regprocedure('public.' || signature) IS NOT NULL) THEN 'PASS' ELSE 'FAIL' END,
         coalesce(string_agg(signature, ', ') FILTER (WHERE to_regprocedure('public.' || signature) IS NULL), 'all present')
  FROM expected_functions
  UNION ALL
  SELECT 'allocation_execute_grants',
         'Authenticated can execute the new functions. Anon and service_role cannot.',
         CASE WHEN bool_and(
           has_function_privilege('authenticated', 'public.' || signature, 'EXECUTE')
           AND NOT has_function_privilege('anon', 'public.' || signature, 'EXECUTE')
           AND NOT has_function_privilege('service_role', 'public.' || signature, 'EXECUTE')
         ) THEN 'PASS' ELSE 'FAIL' END,
         string_agg(signature, ', ')
  FROM new_execute
  UNION ALL
  SELECT 'batch_key_not_executable',
         'The batch key helper is not executable by the API roles.',
         CASE
           WHEN to_regprocedure('public.purchase_order_batch_key(uuid,uuid)') IS NULL THEN 'FAIL'
           WHEN NOT has_function_privilege('anon', 'public.purchase_order_batch_key(uuid,uuid)', 'EXECUTE')
            AND NOT has_function_privilege('authenticated', 'public.purchase_order_batch_key(uuid,uuid)', 'EXECUTE')
            AND NOT has_function_privilege('service_role', 'public.purchase_order_batch_key(uuid,uuid)', 'EXECUTE')
           THEN 'PASS' ELSE 'FAIL'
         END,
         'helper revoked from anon, authenticated, and service_role'
  UNION ALL
  SELECT 'legacy_save_still_granted',
         'The existing single-supplier save remains executable by authenticated only.',
         CASE
           WHEN to_regprocedure('public.save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)') IS NULL THEN 'FAIL'
           WHEN has_function_privilege('authenticated', 'public.save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)', 'EXECUTE')
            AND NOT has_function_privilege('anon', 'public.save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)', 'EXECUTE')
           THEN 'PASS' ELSE 'FAIL'
         END,
         'save_purchase_order signature unchanged'
  UNION ALL
  SELECT 'split_columns',
         'Split reference columns exist and are nullable.',
         CASE
           WHEN (
             SELECT count(*) FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'purchase_orders'
               AND (
                 (column_name = 'split_from_order_id' AND data_type = 'uuid' AND is_nullable = 'YES')
                 OR (column_name = 'split_from_order_number' AND data_type = 'text' AND is_nullable = 'YES')
               )
           ) = 2 THEN 'PASS' ELSE 'FAIL'
         END,
         'split_from_order_id uuid, split_from_order_number text'
  UNION ALL
  SELECT 'audit_table',
         'The audit table keeps a snapshot, allows member select, and rejects client writes.',
         CASE
           WHEN to_regclass('public.purchase_order_audit') IS NULL THEN 'FAIL'
           WHEN (
             SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = to_regclass('public.purchase_order_audit')
           ) AND has_table_privilege('authenticated', 'public.purchase_order_audit', 'SELECT')
            AND NOT has_table_privilege('authenticated', 'public.purchase_order_audit', 'INSERT')
            AND NOT has_table_privilege('authenticated', 'public.purchase_order_audit', 'UPDATE')
            AND NOT has_table_privilege('authenticated', 'public.purchase_order_audit', 'DELETE')
            AND NOT has_table_privilege('anon', 'public.purchase_order_audit', 'SELECT')
            AND EXISTS (
              SELECT 1 FROM pg_constraint
              WHERE conrelid = to_regclass('public.purchase_order_audit') AND contype = 'u'
                AND pg_get_constraintdef(oid) ILIKE '%idempotency_key%'
            ) AND NOT EXISTS (
              SELECT 1 FROM pg_constraint
              WHERE conrelid = to_regclass('public.purchase_order_audit') AND contype = 'f'
                AND confrelid = to_regclass('public.purchase_orders')
            )
           THEN 'PASS' ELSE 'FAIL'
         END,
         'select only, unique idempotency key, no foreign key to the order row'
  UNION ALL
  SELECT 'purchase_writes_still_closed',
         'The browser still cannot write purchase order tables directly.',
         CASE
           WHEN NOT has_table_privilege('authenticated', 'public.purchase_orders', 'INSERT')
            AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'UPDATE')
            AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'DELETE')
            AND NOT has_table_privilege('anon', 'public.purchase_orders', 'SELECT')
           THEN 'PASS' ELSE 'FAIL'
         END,
         'direct writes remain revoked'
  UNION ALL
  SELECT 'reservation_infrastructure',
         'Reservation coverage is enforced when inventory_reservations has business_id, product_id, and remaining_quantity. Absence is not applicable. A partial reservation schema fails closed.',
         CASE
           WHEN to_regclass('public.inventory_reservations') IS NULL
            AND to_regclass('public.inventory_reservation_operations') IS NULL THEN 'NOT APPLICABLE'
           WHEN to_regclass('public.inventory_reservations') IS NOT NULL
            AND (
              SELECT count(*) FROM information_schema.columns
              WHERE table_schema = 'public' AND table_name = 'inventory_reservations'
                AND (
                  (column_name = 'business_id' AND data_type = 'uuid')
                  OR (column_name = 'product_id' AND data_type = 'uuid')
                  OR (column_name = 'remaining_quantity' AND data_type = 'integer')
                )
            ) = 3 THEN 'PASS'
           ELSE 'FAIL'
         END,
         CASE
           WHEN to_regclass('public.inventory_reservations') IS NULL
            AND to_regclass('public.inventory_reservation_operations') IS NULL
             THEN 'neither reservation table is deployed'
           WHEN to_regclass('public.inventory_reservations') IS NULL
             THEN 'inventory_reservation_operations exists without inventory_reservations'
           ELSE (
             SELECT coalesce(string_agg(column_name || ' ' || data_type, ', ' ORDER BY column_name), 'required columns missing')
             FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'inventory_reservations'
               AND column_name IN ('business_id', 'product_id', 'remaining_quantity')
           )
         END
  UNION ALL
  SELECT 'reservation_helpers_locked',
         'The reservation helpers exist and are not executable by the API roles.',
         CASE
           WHEN to_regprocedure('public.purchase_order_reservation_state()') IS NULL
             OR to_regprocedure('public.purchase_order_reserved_quantity(uuid,uuid)') IS NULL THEN 'FAIL'
           WHEN NOT has_function_privilege('anon', 'public.purchase_order_reservation_state()', 'EXECUTE')
            AND NOT has_function_privilege('authenticated', 'public.purchase_order_reservation_state()', 'EXECUTE')
            AND NOT has_function_privilege('service_role', 'public.purchase_order_reservation_state()', 'EXECUTE')
            AND NOT has_function_privilege('anon', 'public.purchase_order_reserved_quantity(uuid,uuid)', 'EXECUTE')
            AND NOT has_function_privilege('authenticated', 'public.purchase_order_reserved_quantity(uuid,uuid)', 'EXECUTE')
            AND NOT has_function_privilege('service_role', 'public.purchase_order_reserved_quantity(uuid,uuid)', 'EXECUTE')
            AND to_regprocedure('public.purchase_order_goods_receipt_count(uuid,uuid)') IS NOT NULL
            AND NOT has_function_privilege('anon', 'public.purchase_order_goods_receipt_count(uuid,uuid)', 'EXECUTE')
            AND NOT has_function_privilege('authenticated', 'public.purchase_order_goods_receipt_count(uuid,uuid)', 'EXECUTE')
            AND NOT has_function_privilege('service_role', 'public.purchase_order_goods_receipt_count(uuid,uuid)', 'EXECUTE')
           THEN 'PASS' ELSE 'FAIL'
         END,
         'helpers revoked from anon, authenticated, and service_role'
  UNION ALL
  SELECT 'goods_receipts_dependency',
         'goods_receipts may reference purchase orders only with NO ACTION, so a deletion cannot remove the receipt.',
         CASE
           WHEN to_regclass('public.goods_receipts') IS NULL THEN 'NOT APPLICABLE'
           WHEN EXISTS (
             SELECT 1 FROM pg_constraint c
             WHERE c.contype = 'f'
               AND c.conrelid = to_regclass('public.goods_receipts')
               AND c.confrelid = to_regclass('public.purchase_orders')
               AND c.confdeltype::text = 'a'
           ) THEN 'PASS'
           ELSE 'FAIL'
         END,
         coalesce((
           SELECT string_agg(att.attname || '->' || refatt.attname || ':' || c.confdeltype::text, ', ' ORDER BY att.attname)
           FROM pg_constraint c
           JOIN LATERAL unnest(c.conkey, c.confkey) AS cols(src, dst) ON true
           JOIN pg_attribute att ON att.attrelid = c.conrelid AND att.attnum = cols.src AND NOT att.attisdropped
           JOIN pg_attribute refatt ON refatt.attrelid = c.confrelid AND refatt.attnum = cols.dst AND NOT refatt.attisdropped
           WHERE c.contype = 'f'
             AND c.conrelid = to_regclass('public.goods_receipts')
             AND c.confrelid = to_regclass('public.purchase_orders')
         ), 'goods_receipts has no foreign key to purchase_orders')
  UNION ALL
  SELECT 'po4_unchanged_shape',
         'PO-4 still exists and has no split reference.',
         CASE
           WHEN (SELECT count(*) FROM po4) = 0 THEN 'FAIL'
           WHEN (SELECT count(*) FROM po4) > 1 THEN 'UNKNOWN'
           WHEN to_regclass('public.purchase_order_audit') IS NULL THEN 'FAIL'
           WHEN EXISTS (SELECT 1 FROM po4 WHERE split_from_order_id IS NOT NULL OR split_from_order_number IS NOT NULL) THEN 'FAIL'
           ELSE 'PASS'
         END,
         'compare the po4 object below with the preflight po4 object'
)
SELECT jsonb_build_object(
  'script', 'purchase-order-allocation-verify',
  'read_only', current_setting('transaction_read_only') = 'on',
  'overall', CASE
    WHEN EXISTS (SELECT 1 FROM checks WHERE result = 'FAIL') THEN 'FAIL'
    WHEN EXISTS (SELECT 1 FROM checks WHERE result = 'UNKNOWN') THEN 'UNKNOWN'
    ELSE 'PASS'
  END,
  'checks', (SELECT jsonb_agg(jsonb_build_object('id', id, 'requirement', requirement, 'result', result, 'evidence', evidence) ORDER BY id) FROM checks),
  'po4', (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id', o.id,
      'business_id', o.business_id,
      'order_number', o.order_number,
      'status', o.status,
      'supplier_id', o.supplier_id,
      'supplier_name', o.supplier_name,
      'version', o.version,
      'ordered_on', o.ordered_on,
      'expected_on', o.expected_on,
      'notes', o.notes,
      'split_from_order_id', o.split_from_order_id,
      'split_from_order_number', o.split_from_order_number,
      'lines', (
        SELECT coalesce(jsonb_agg(jsonb_build_object(
          'line_id', l.line_id, 'product_id', l.product_id, 'brand', l.brand, 'model', l.model,
          'size_label', l.size_label, 'ordered_qty', l.ordered_qty, 'received_qty', l.received_qty,
          'agreed_unit_cost', l.agreed_unit_cost
        ) ORDER BY l.line_id), '[]'::jsonb)
        FROM po4_lines l WHERE l.purchase_order_id = o.id
      ),
      'receipt_count', (SELECT count(*) FROM public.purchase_receipts r WHERE r.purchase_order_id = o.id),
      'movement_count', (
        SELECT count(*) FROM public.inventory_actions a
        WHERE a.reference_meta->>'order_id' = o.id::text
           OR (a.reference_type = 'purchase_order' AND a.reference_id = o.id)
      ),
      'goods_receipt_count', public.purchase_order_goods_receipt_count(o.id, NULL),
      'goods_receipt_fk', (
        SELECT coalesce(string_agg(att.attname || '->' || refatt.attname || ':' || c.confdeltype::text, ', ' ORDER BY att.attname), 'none')
        FROM pg_constraint c
        JOIN LATERAL unnest(c.conkey, c.confkey) AS cols(src, dst) ON true
        JOIN pg_attribute att ON att.attrelid = c.conrelid AND att.attnum = cols.src AND NOT att.attisdropped
        JOIN pg_attribute refatt ON refatt.attrelid = c.confrelid AND refatt.attnum = cols.dst AND NOT refatt.attisdropped
        WHERE c.contype = 'f'
          AND c.conrelid = to_regclass('public.goods_receipts')
          AND c.confrelid = to_regclass('public.purchase_orders')
      )
    ) ORDER BY o.business_id), '[]'::jsonb)
    FROM po4 o
  ),
  'compare_later', jsonb_build_object(
    'purchase_orders', (SELECT count(*) FROM public.purchase_orders),
    'purchase_order_lines', (SELECT count(*) FROM public.purchase_order_lines),
    'purchase_receipts', (SELECT count(*) FROM public.purchase_receipts),
    'inventory_actions', (SELECT count(*) FROM public.inventory_actions),
    'po4_product_stock', (
      SELECT coalesce(jsonb_agg(jsonb_build_object('product_id', p.id, 'quantity', p.quantity) ORDER BY p.id), '[]'::jsonb)
      FROM public.products p
      WHERE p.id IN (SELECT product_id FROM po4_lines WHERE product_id IS NOT NULL)
    )
  )
) AS verification;

COMMIT;
