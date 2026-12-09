// Read-only snapshot contract for HI.2. These statements do not insert, update,
// or delete business data. Run them in one REPEATABLE READ READ ONLY transaction
// after authorizeReconstruction has accepted the actor. Do not open this loader
// from a service-role path that skips that check.

export const READ_ONLY_SNAPSHOT_PREAMBLE = 'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;';
export const READ_ONLY_SNAPSHOT_CLOSE = 'COMMIT;';

const businessParam = '$1::uuid';

export const RECONSTRUCTION_SNAPSHOT_QUERIES = {
  products: `
    SELECT id, business_id, name, barcode, quantity, cost, created_at, archived_at
    FROM public.products
    WHERE business_id = ${businessParam}
  `,
  movements: `
    SELECT id, business_id, product_id, action_type, quantity_changed,
           quantity_before, quantity_after, timestamp, reverses_action_id,
           purchase_unit_ils, cost_snapshot_ils
    FROM public.inventory_actions
    WHERE business_id = ${businessParam}
  `,
  audits: `
    SELECT id, business_id, target_id, action_type, timestamp, created_at, details
    FROM public.audit_logs
    WHERE business_id = ${businessParam}
      AND target_type = 'product'
  `,
  costEvents: `
    SELECT id, business_id, product_id, previous_cost, new_cost, recorded_at, evidence_kind, source
    FROM public.product_cost_events
    WHERE business_id = ${businessParam}
  `,
  saleLines: `
    SELECT id, business_id, product_id, inventory_action_id, quantity, unit_cost_ils
    FROM public.sale_lines
    WHERE business_id = ${businessParam}
  `,
  purchaseReceiptLines: `
    SELECT id, business_id, product_id, quantity, actual_unit_cost
    FROM public.purchase_receipt_lines
    WHERE business_id = ${businessParam}
  `,
  importReceiptLines: `
    SELECT id, business_id, product_id, inventory_action_id, received_quantity
    FROM public.import_receipt_items
    WHERE business_id = ${businessParam}
  `,
} as const;

export function assertSnapshotQueriesAreReadOnly(queries: Record<string, string> = RECONSTRUCTION_SNAPSHOT_QUERIES): void {
  const forbidden = /\b(insert|update|delete|alter|drop|create|grant|revoke|truncate|copy)\b/i;
  for (const [name, sql] of Object.entries(queries)) {
    if (forbidden.test(sql)) throw new Error(`reconstruction query ${name} is not read-only`);
    if (!sql.includes('business_id = $1::uuid')) throw new Error(`reconstruction query ${name} is not business-scoped`);
  }
  if (!READ_ONLY_SNAPSHOT_PREAMBLE.includes('READ ONLY')) throw new Error('snapshot preamble is not read only');
}
