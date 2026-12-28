import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

const read = (path: string) => readFileSync(path, 'utf8');

const preflight = read('docs/v2/s7-manager-editor/01-preflight.READONLY.sql');
const migration = read('docs/v2/s7-manager-editor/02-migration.UNAPPLIED.sql');
const verify = read('docs/v2/s7-manager-editor/03-verify.READONLY.sql');
const rollback = read('docs/v2/s7-manager-editor/04-rollback.UNAPPLIED.sql');
const isolated = read('docs/v2/s7-manager-editor/05-isolated.TEST.sql');
const dialog = read('src/components/inventory/EditProductDialog.tsx');
const api = read('src/lib/catalog/tireCatalogApi.ts');

assert.equal(existsSync('supabase/migrations/02-migration.UNAPPLIED.sql'), false);
assert.equal(existsSync('docs/v2/s7-manager-editor/02-migration.UNAPPLIED.sql'), true);
assert.equal(preflight.includes('READONLY'), true);
assert.equal(migration.includes('UNAPPLIED'), true);
assert.equal(verify.includes('READONLY'), true);
assert.equal(rollback.includes('UNAPPLIED'), true);
assert.equal(isolated.includes('Do not run on production'), true);

assert.equal(migration.includes('manager_save_product_editor'), true);
assert.equal(migration.includes('manager_require_session'), true);
assert.equal(migration.includes('set_product_purchase_cost'), true);
assert.equal(migration.includes('catalog_set_product_manufacturer_at'), true);
assert.equal(migration.includes('confirm_product_tire_specification_at'), true);
assert.equal(migration.includes('confirm_product_tire_performance_at'), true);
assert.equal(migration.includes("ERRCODE = 'PT409'"), true);
assert.equal(migration.includes('quantity stays on the inventory contract'), true);
assert.equal(migration.includes('REVOKE INSERT, UPDATE, DELETE ON TABLE public.product_tire_specs'), true);
assert.equal(migration.includes('REVOKE INSERT, UPDATE, DELETE ON TABLE public.product_thresholds'), true);
assert.equal(migration.includes('GRANT UPDATE ON TABLE public.products'), false);
assert.equal(migration.includes('GRANT UPDATE (cost'), false);

assert.equal(dialog.includes("from('products')"), false);
assert.equal(dialog.includes(".from('product_thresholds')\n              .upsert"), false);
assert.equal(dialog.includes('saveProductEditor'), true);
assert.equal(dialog.includes('onSaveNext'), true);
assert.equal(api.includes("from('product_tire_specs')\n      .insert"), false);
assert.equal(api.includes("from('product_tire_specs')\n    .update"), false);
assert.equal(api.includes('manager_save_product_editor'), true);
assert.equal(api.includes('confirm_product_tire_specification_at'), false);
assert.equal(api.includes('confirm_product_tire_performance_at'), false);

assert.equal(rollback.includes('DROP FUNCTION IF EXISTS public.manager_save_product_editor'), true);
assert.equal(rollback.includes('GRANT UPDATE (cost'), false);
assert.equal(verify.includes('authenticated_spec_width_update'), true);
assert.equal(verify.includes('employee_quick_sale_execute'), true);
