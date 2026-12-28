import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';

const read = (path: string) => readFileSync(path, 'utf8');

const preflight = read('docs/v2/s8-sale-price-cost/01-preflight.READONLY.sql');
const migration = read('docs/v2/s8-sale-price-cost/02-migration.UNAPPLIED.sql');
const verify = read('docs/v2/s8-sale-price-cost/03-verify.READONLY.sql');
const rollback = read('docs/v2/s8-sale-price-cost/04-rollback.UNAPPLIED.sql');
const isolated = read('docs/v2/s8-sale-price-cost/05-isolated.TEST.sql');

assert.equal(existsSync('supabase/migrations/02-migration.UNAPPLIED.sql'), false);
assert.equal(existsSync('docs/v2/s8-sale-price-cost/02-migration.UNAPPLIED.sql'), true);
assert.equal(preflight.includes('READONLY'), true);
assert.equal(migration.includes('UNAPPLIED'), true);
assert.equal(verify.includes('READONLY'), true);
assert.equal(rollback.includes('UNAPPLIED'), true);
assert.equal(isolated.includes('Do not run on production'), true);

assert.equal(migration.includes('CREATE OR REPLACE FUNCTION public.complete_quick_sale'), true);
assert.equal(migration.includes('CREATE OR REPLACE FUNCTION public.record_legacy_sale'), true);
assert.equal(migration.includes('price override rejected'), false);
assert.equal(migration.includes('catalog price required'), true);
assert.equal(migration.includes('Catalog retail is the default charged price'), true);
assert.equal(migration.includes('Catalog retail is the default charged total'), true);
assert.equal(migration.includes('v_vat numeric(6, 4) := 0.1800'), true);
assert.equal(migration.includes('cost_snapshot_ils'), true);
assert.equal(migration.includes('salesperson_employee_id'), true);
assert.equal(migration.includes('SET quantity = v_stock - v_qty'), true);
assert.equal(migration.includes('SET price'), false);
assert.equal(migration.includes('GRANT UPDATE'), false);

assert.equal(rollback.includes('price override rejected'), true);
assert.equal(rollback.includes('CREATE OR REPLACE FUNCTION public.complete_quick_sale'), true);
assert.equal(rollback.includes('CREATE OR REPLACE FUNCTION public.record_legacy_sale'), true);

const saleUi = read('src/components/v2/sale/QuickSaleV2.tsx');
assert.equal(saleUi.includes('setDraftUnitPrice'), true);
assert.equal(saleUi.includes('canPrice'), false);
assert.equal(saleUi.includes('listUnitGross: product.price'), true);

const inventoryHook = read('src/hooks/useInventoryProductsPage.tsx');
assert.equal(inventoryHook.includes('operational_inventory_products_page'), true);
assert.equal(inventoryHook.includes('projectOperationalProducts'), true);

const operational = read('src/lib/v2/operationalCatalog.ts');
assert.equal(operational.includes("'cost'"), false);

const managerReads = read('src/lib/v2/managerReads.ts');
assert.equal(managerReads.includes('manager_product_costs'), true);
assert.equal(managerReads.includes('cost: null'), true);
