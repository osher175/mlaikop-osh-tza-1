-- READ ONLY. Run the whole script in the Supabase SQL Editor before approving
-- docs/v2/purchase-order-allocation.UNAPPLIED.sql.
-- One JSON result. Purchase-order compatibility and PO-4 only.
-- No customer, user, or secret columns. This script does not insert, update, or delete.

BEGIN READ ONLY;
SET LOCAL statement_timeout = '20s';

WITH required_columns AS (
  SELECT * FROM (VALUES
    ('purchase_orders', 'id', 'uuid'),
    ('purchase_orders', 'business_id', 'uuid'),
    ('purchase_orders', 'supplier_id', 'uuid'),
    ('purchase_orders', 'ordering_employee_id', 'uuid'),
    ('purchase_orders', 'order_number', 'text'),
    ('purchase_orders', 'ordered_on', 'date'),
    ('purchase_orders', 'expected_on', 'date'),
    ('purchase_orders', 'notes', 'text'),
    ('purchase_orders', 'status', 'text'),
    ('purchase_orders', 'close_reason', 'text'),
    ('purchase_orders', 'idempotency_key', 'uuid'),
    ('purchase_orders', 'last_request_key', 'uuid'),
    ('purchase_orders', 'version', 'integer'),
    ('purchase_orders', 'created_by', 'uuid'),
    ('purchase_order_lines', 'id', 'uuid'),
    ('purchase_order_lines', 'business_id', 'uuid'),
    ('purchase_order_lines', 'purchase_order_id', 'uuid'),
    ('purchase_order_lines', 'product_id', 'uuid'),
    ('purchase_order_lines', 'ordered_qty', 'integer'),
    ('purchase_order_lines', 'received_qty', 'integer'),
    ('purchase_order_lines', 'agreed_unit_cost', 'numeric'),
    ('products', 'id', 'uuid'),
    ('products', 'business_id', 'uuid'),
    ('products', 'quantity', 'integer'),
    ('suppliers', 'id', 'uuid'),
    ('suppliers', 'business_id', 'uuid'),
    ('employees', 'id', 'uuid'),
    ('employees', 'business_id', 'uuid'),
    ('employees', 'is_active', 'boolean'),
    ('inventory_actions', 'business_id', 'uuid'),
    ('inventory_actions', 'reference_type', 'text'),
    ('inventory_actions', 'reference_id', 'uuid'),
    ('inventory_actions', 'reference_meta', 'jsonb')
  ) AS required(table_name, column_name, data_type)
),
column_checks AS (
  SELECT r.table_name, r.column_name, r.data_type AS expected_type, c.data_type AS actual_type,
         c.column_name IS NOT NULL AND c.data_type = r.data_type AS matches
  FROM required_columns r
  LEFT JOIN information_schema.columns c
    ON c.table_schema = 'public' AND c.table_name = r.table_name AND c.column_name = r.column_name
),
functions_present AS (
  SELECT * FROM (VALUES
    ('save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)', true),
    ('post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)', true),
    ('is_business_member(uuid,uuid)', true),
    ('can_business_write(uuid)', true),
    ('save_purchase_order_batch(uuid,uuid,boolean,uuid,date,date,text,text,jsonb)', false),
    ('revise_purchase_order(uuid,uuid,integer,uuid,uuid,date,text,text,jsonb)', false),
    ('cancel_purchase_order(uuid,uuid,integer,uuid,text)', false),
    ('delete_purchase_order(uuid,uuid,integer,uuid,text)', false),
    ('purchase_order_reservation_state()', false),
    ('purchase_order_reserved_quantity(uuid,uuid)', false),
    ('purchase_order_goods_receipt_count(uuid,uuid)', false)
  ) AS expected(signature, should_exist)
),
function_checks AS (
  SELECT signature, should_exist, to_regprocedure('public.' || signature) IS NOT NULL AS exists_now
  FROM functions_present
),
fk_targets AS (
  SELECT c.conrelid::regclass::text AS referencing_table, c.confdeltype AS delete_action
  FROM pg_constraint c
  WHERE c.contype = 'f' AND c.confrelid = to_regclass('public.purchase_orders')
),
po4 AS (
  SELECT o.id, o.business_id, o.order_number, o.status, o.supplier_id, s.name AS supplier_name,
         o.version, o.expected_on, o.ordered_on, o.notes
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
         'The preflight transaction cannot write.' AS requirement,
         CASE WHEN current_setting('transaction_read_only') = 'on' THEN 'PASS' ELSE 'FAIL' END AS result,
         current_setting('transaction_read_only') AS evidence
  UNION ALL
  SELECT 'required_columns',
         'Purchase orders, lines, products, suppliers, employees, and inventory references have the expected types.',
         CASE WHEN bool_and(matches) THEN 'PASS' ELSE 'FAIL' END,
         coalesce(string_agg(table_name || '.' || column_name || ' expected ' || expected_type || ' actual ' || coalesce(actual_type, 'missing'), '; ')
                  FILTER (WHERE NOT matches), 'all required columns match')
  FROM column_checks
  UNION ALL
  SELECT 'created_by_default',
         'purchase_orders.created_by has a default so batch creation can omit it.',
         CASE
           WHEN column_default IS NULL THEN 'FAIL'
           WHEN column_default ILIKE '%auth.uid%' THEN 'PASS'
           ELSE 'UNKNOWN'
         END,
         coalesce(column_default, 'no default')
  FROM (
    SELECT (
      SELECT column_default FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'purchase_orders' AND column_name = 'created_by'
    ) AS column_default
  ) created_by_default
  UNION ALL
  SELECT 'deployed_functions',
         'The deployed single-supplier save and receipt functions are present.',
         CASE WHEN (bool_and(exists_now) FILTER (WHERE should_exist)) THEN 'PASS' ELSE 'FAIL' END,
         string_agg(signature, ', ') FILTER (WHERE should_exist AND NOT exists_now)
  FROM function_checks
  UNION ALL
  SELECT 'new_functions_absent',
         'The allocation functions are not already deployed.',
         CASE WHEN (bool_or(exists_now) FILTER (WHERE NOT should_exist)) THEN 'FAIL' ELSE 'PASS' END,
         coalesce(string_agg(signature, ', ') FILTER (WHERE NOT should_exist AND exists_now), 'none of the new functions exist')
  FROM function_checks
  UNION ALL
  SELECT 'save_purchase_order_grants',
         'Authenticated may execute the deployed save. Anon may not.',
         CASE
           WHEN to_regprocedure('public.save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)') IS NULL THEN 'FAIL'
           WHEN has_function_privilege('authenticated', 'public.save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)', 'EXECUTE')
            AND NOT has_function_privilege('anon', 'public.save_purchase_order(uuid,uuid,boolean,uuid,uuid,date,jsonb,uuid,integer,date,text,text)', 'EXECUTE')
           THEN 'PASS' ELSE 'FAIL'
         END,
         'authenticated execute and anon denied'
  UNION ALL
  SELECT 'purchase_table_grants',
         'Authenticated can select purchase orders and cannot insert, update, or delete them.',
         CASE
           WHEN to_regclass('public.purchase_orders') IS NULL THEN 'FAIL'
           WHEN has_table_privilege('authenticated', 'public.purchase_orders', 'SELECT')
            AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'INSERT')
            AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'UPDATE')
            AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'DELETE')
            AND NOT has_table_privilege('anon', 'public.purchase_orders', 'SELECT')
           THEN 'PASS' ELSE 'FAIL'
         END,
         'select only for authenticated'
  UNION ALL
  SELECT 'purchase_rls',
         'Purchase order tables have row security enabled.',
         CASE WHEN bool_and(c.relrowsecurity) THEN 'PASS' ELSE 'FAIL' END,
         string_agg(c.relname || ':' || c.relrowsecurity::text, ', ')
  FROM pg_class c
  WHERE c.oid IN (
    to_regclass('public.purchase_orders'),
    to_regclass('public.purchase_order_lines'),
    to_regclass('public.purchase_receipts'),
    to_regclass('public.purchase_receipt_lines'),
    to_regclass('public.purchase_order_events')
  )
  UNION ALL
  SELECT 'new_objects_absent',
         'Split columns and purchase_order_audit are not already present.',
         CASE
           WHEN EXISTS (
             SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'purchase_orders'
               AND column_name IN ('split_from_order_id', 'split_from_order_number')
           ) OR to_regclass('public.purchase_order_audit') IS NOT NULL
           THEN 'FAIL' ELSE 'PASS'
         END,
         'expected absent before approval'
  UNION ALL
  SELECT 'order_constraints',
         'Orders reject an unknown status and keep one idempotency key per business.',
         CASE
           WHEN to_regclass('public.purchase_orders') IS NULL THEN 'FAIL'
           WHEN EXISTS (
             SELECT 1 FROM pg_constraint
             WHERE conrelid = to_regclass('public.purchase_orders') AND contype = 'c'
               AND pg_get_constraintdef(oid) ILIKE '%awaiting_receipt%'
           ) AND EXISTS (
             SELECT 1 FROM pg_constraint
             WHERE conrelid = to_regclass('public.purchase_orders') AND contype = 'u'
               AND pg_get_constraintdef(oid) ILIKE '%idempotency_key%'
           ) THEN 'PASS' ELSE 'FAIL'
         END,
         'status check and idempotency unique'
  UNION ALL
  SELECT 'line_quantity_constraints',
         'Ordered quantity is positive and received quantity cannot exceed it.',
         CASE
           WHEN to_regclass('public.purchase_order_lines') IS NULL THEN 'FAIL'
           WHEN EXISTS (
             SELECT 1 FROM pg_constraint
             WHERE conrelid = to_regclass('public.purchase_order_lines') AND contype = 'c'
               AND pg_get_constraintdef(oid) ILIKE '%ordered_qty > 0%'
           ) AND EXISTS (
             SELECT 1 FROM pg_constraint
             WHERE conrelid = to_regclass('public.purchase_order_lines') AND contype = 'c'
               AND pg_get_constraintdef(oid) ILIKE '%received_qty <= ordered_qty%'
           ) THEN 'PASS' ELSE 'FAIL'
         END,
         'line quantity checks'
  UNION ALL
  SELECT 'inventory_reference_type',
         'Inventory movement reference_id is uuid, matching the corrected delete check.',
         CASE
           WHEN NOT EXISTS (
             SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'reference_id'
           ) THEN 'FAIL'
           WHEN (
             SELECT data_type FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'reference_id'
           ) = 'uuid' THEN 'PASS' ELSE 'FAIL'
         END,
         (
           SELECT coalesce(data_type, 'missing') FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'reference_id'
         )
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
  SELECT 'supplier_invoice_link',
         'Supplier invoices are not tied to a purchase order id.',
         CASE
           WHEN to_regclass('public.supplier_invoices') IS NULL THEN 'UNKNOWN'
           WHEN EXISTS (
             SELECT 1 FROM information_schema.columns
             WHERE table_schema = 'public' AND table_name = 'supplier_invoices' AND column_name = 'purchase_order_id'
           ) THEN 'FAIL' ELSE 'PASS'
         END,
         'no purchase_order_id column means an invoice row is not deleted with an order'
  UNION ALL
  SELECT 'order_foreign_keys',
         'Only the known purchase tables reference purchase_orders.',
         CASE
           WHEN EXISTS (
             SELECT 1 FROM fk_targets
             WHERE referencing_table NOT IN (
               'purchase_order_lines', 'purchase_receipts', 'purchase_receipt_lines', 'purchase_order_events', 'goods_receipts',
               'public.purchase_order_lines', 'public.purchase_receipts', 'public.purchase_receipt_lines', 'public.purchase_order_events', 'public.goods_receipts'
             )
           ) THEN 'UNKNOWN'
           WHEN EXISTS (
             SELECT 1 FROM fk_targets
             WHERE referencing_table IN ('goods_receipts', 'public.goods_receipts')
               AND delete_action::text IS DISTINCT FROM 'a'
           ) THEN 'FAIL'
           WHEN EXISTS (SELECT 1 FROM fk_targets) THEN 'PASS' ELSE 'FAIL'
         END,
         coalesce((SELECT string_agg(referencing_table || ':' || delete_action::text, ', ') FROM fk_targets), 'no foreign keys')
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
  SELECT 'po4_present',
         'PO-4 exists and can be inspected without changing it.',
         CASE WHEN (SELECT count(*) FROM po4) = 0 THEN 'FAIL'
              WHEN (SELECT count(*) FROM po4) = 1 THEN 'PASS' ELSE 'UNKNOWN' END,
         (SELECT count(*)::text || ' order(s) numbered PO-4' FROM po4)
)
SELECT jsonb_build_object(
  'script', 'purchase-order-allocation-preflight',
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
) AS preflight;

COMMIT;
