import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const migration = read('../../../docs/v2/historical-inventory-preservation.UNAPPLIED.sql');
const receipt = read('../../../docs/v2/purchase-order-receipts.UNAPPLIED.sql');
const rollback = read('../../../docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql');

const between = (source: string, start: string, end: string) => {
  const from = source.indexOf(start);
  const to = source.indexOf(end, from + start.length);
  assert.equal(from >= 0 && to > from, true);
  return source.slice(from, to);
};

assert.equal(between(receipt, 'AS $post$', '$post$;'), between(migration, 'AS $post$', '$post$;'));
assert.equal(migration.includes('ON DELETE RESTRICT'), true);
assert.equal(migration.includes('ON DELETE SET NULL'), false);
assert.equal(migration.includes('ON DELETE CASCADE'), false);
assert.equal(migration.includes('ABS('), false);
assert.equal(migration.includes('0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f'), false);
assert.equal(migration.includes('1696'), false);
assert.equal(migration.includes('66223'), false);
assert.equal(migration.includes('245345'), false);
assert.equal(migration.includes('transaction_date'), false);
assert.equal(migration.split('INSERT INTO public.product_cost_events').length - 1, 2);
assert.equal(migration.includes("evidence_kind IN ('observed_change', 'migration_baseline')"), true);
assert.equal(migration.includes("'observed_change'"), true);
assert.equal(migration.includes("'migration_baseline'"), true);
assert.equal(migration.includes('product history is preserved'), true);
assert.equal(migration.includes('historical cost evidence is immutable'), true);
assert.equal(migration.includes('לא ניתן להעביר לארכיון מוצר עם מלאי רשום'), true);
assert.equal(migration.includes('quantity_before, quantity_after'), true);
assert.equal(migration.includes('quantity_written_off'), true);
assert.equal(migration.includes('AND p.archived_at IS NULL'), true);

const receiptBody = between(migration, 'AS $post$', '$post$;');
const receiptInsert = receiptBody.indexOf('INSERT INTO public.inventory_actions');
const receiptUpdate = receiptBody.indexOf('UPDATE public.products');
assert.equal(receiptInsert > 0 && receiptInsert < receiptUpdate, true);
assert.equal(receiptBody.includes('purchase_unit_ils'), true);
assert.equal(receiptBody.includes("set_config('mlaiko.cost_source', 'purchase_receipt', true)"), true);
const guard = `IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';`;
assert.equal(receipt.split(guard).length - 1, 2);
assert.equal(receipt.includes('GRANT INSERT'), false);
assert.equal(receipt.includes('GRANT UPDATE'), false);
assert.equal(receipt.includes('GRANT DELETE'), false);
assert.equal(receipt.includes('ALTER TABLE public.products'), false);
assert.equal(receipt.includes('ALTER TABLE public.inventory_actions'), false);

const activeFiles = [
  '../../../src/hooks/useProducts.tsx',
  '../../../src/hooks/useOptimizedProducts.tsx',
  '../../../src/hooks/useInventoryProductsPage.tsx',
  '../../../src/lib/data/getSummaryStats.ts',
  '../../../src/hooks/v2/useV2Dashboard.ts',
  '../../../src/components/v2/inventory/InventoryV2.tsx',
  '../../../src/components/v2/procurement/NewPurchaseOrderDialog.tsx',
  '../../../src/components/v2/procurement/GoodsReceivingV2.tsx',
  '../../../src/components/v2/reports/ReportsV2.tsx',
  '../../../src/components/inventory/StaleProductsPanel.tsx',
  '../../../src/components/inventory/ExpirationAlertsPanel.tsx',
  '../../../src/components/import/LinkProductDialog.tsx',
  '../../../src/components/import/wizard/CreateImportWizard.tsx',
  '../../../src/components/procurement/ProductPairsTable.tsx',
];
for (const file of activeFiles) {
  const source = read(file);
  const usesServerPage = file.endsWith('useInventoryProductsPage.tsx');
  assert.equal(source.includes(".is('archived_at', null)") || usesServerPage, true, file);
}
assert.equal(read('../../../src/components/v2/procurement/SupplierReturnsV2.tsx').includes(".is('archived_at', null)"), false);
assert.equal(read('../../../src/hooks/v2/useMovementJournal.ts').includes(".is('archived_at', null)"), false);
assert.equal(read('../../../src/components/inventory/DeleteProductDialog.tsx').includes(".delete("), false);
assert.equal(read('../../../src/components/inventory/DeleteProductDialog.tsx').includes('archive_product'), true);
assert.equal(read('../../../src/hooks/useProducts.tsx').includes(".from('products')\n        .delete("), false);
assert.equal(read('../../../supabase/functions/club-api/catalog.ts').includes('!row.archivedAt'), true);
assert.equal(read('../../../supabase/functions/club-api/index.ts').includes('archived_at'), true);
assert.equal(rollback.includes('archived_at IS NOT NULL'), true);
assert.equal(rollback.includes('product_cost_events'), true);
assert.equal(rollback.includes("evidence_kind IS DISTINCT FROM 'migration_baseline'"), true);
assert.equal(rollback.includes('quantity_before IS NOT NULL'), true);
assert.equal(rollback.includes('product_reactivated'), true);
assert.equal(migration.includes('reactivate_product'), true);
assert.equal(migration.includes('ARCHIVED_PRODUCT'), true);
assert.equal(migration.includes('11162807aa387af9beda604ef555a845'), true);
assert.equal(migration.includes('da6edad9116597c67eb67109bdfc6926'), true);
assert.equal(migration.includes('682f36269b783c9470acef6fef278080'), true);
assert.equal(read('../../../docs/v2/historical-inventory-preservation-preflight.READONLY.sql').includes('11162807aa387af9beda604ef555a845'), true);
assert.equal(read('../../../docs/v2/historical-inventory-preservation-preflight.READONLY.sql').includes('execute_inventory_transaction'), true);
assert.equal(read('../../../docs/v2/historical-inventory-preservation-preflight.READONLY.sql').includes('post_purchase_receipt'), true);
assert.equal(read('../../../docs/v2/historical-inventory-preservation-preflight.READONLY.sql').includes('search_products'), true);
assert.equal(migration.includes('CREATE OR REPLACE VIEW public.products_automation_view'), false);
assert.equal(migration.includes('CREATE OR REPLACE VIEW public.stale_products'), false);
assert.equal(rollback.includes('products_automation_view'), false);
assert.equal(rollback.includes('CREATE VIEW public.stale_products'), false);
assert.equal(migration.includes('execute_inventory_transaction is not the expected pre-HI.1 stock transaction'), true);
assert.equal(migration.includes('post_purchase_receipt is not the expected pre-HI.1 receipt'), true);
assert.equal(migration.includes('search_products is not the expected pre-HI.1 catalog search'), true);
assert.equal(migration.includes('inventory_products_page is not the expected pre-HI.1 catalog page'), true);
assert.equal(read('../../../src/components/inventory/DeleteProductDialog.tsx').includes('התאמת מלאי או החזרה לספק'), true);
