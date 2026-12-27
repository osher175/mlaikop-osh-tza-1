import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
const read = (path: string) => readFileSync(path, 'utf8');

const catalog = read('src/lib/v2/operationalCatalog.ts');
assert.equal(catalog.includes("'cost'"), false);
assert.equal(catalog.includes('projectOperationalProduct'), true);

const routes = read('src/lib/v2/managerRoutes.ts');
assert.equal(routes.includes("'/inventory'"), true);
assert.equal(routes.includes("'/sale'"), true);
assert.equal(routes.includes("'/dashboard'"), false);

const nav = read('src/components/v2/navConfig.ts');
assert.equal(nav.includes("if (!elevated)"), true);
assert.equal(nav.includes("key: 'inventory'"), true);
assert.equal(nav.includes("key: 'sales'"), true);

const session = read('src/lib/v2/managerSession.ts');
assert.equal(session.includes('localStorage'), false);
assert.equal(session.includes('sessionStorage'), false);
assert.equal(session.includes('x-mlaiko-manager-token'), true);

const fetchGuard = read('src/lib/auth/browserLock.ts');
assert.equal(fetchGuard.includes('x-mlaiko-manager-token') || fetchGuard.includes('MANAGER_TOKEN_HEADER'), true);

const inventoryHook = read('src/hooks/useInventoryProductsPage.tsx');
assert.equal(inventoryHook.includes('operational_inventory_products_page'), true);
assert.equal(inventoryHook.includes('projectOperationalProducts'), true);

const saleWrite = read('src/lib/v2/quickSaleWrite.ts');
assert.equal(saleWrite.includes('costComplete'), false);

const saleUi = read('src/components/v2/sale/QuickSaleV2.tsx');
assert.equal(saleUi.includes('MANAGER_REQUIRED_PRICE'), true);
assert.equal(saleUi.includes('elevated && <button'), true);

const drafts = read('src/lib/v2/saleDraft.ts');
assert.equal(drafts.includes('clearSensitiveSaleDrafts'), true);
assert.equal(drafts.includes('unitCost: null'), true);

const app = read('src/App.tsx');
assert.equal(app.includes('ManagerModeProvider'), true);
assert.equal(app.includes('OperationalRouteGuard'), true);

const contracts = read('docs/v2/s4-manager-mode/01-contracts.UNAPPLIED.sql');
assert.equal(contracts.includes('manager_product_costs'), true);
assert.equal(contracts.includes("'cost'"), false);
assert.equal(existsSync('supabase/migrations/01-contracts.UNAPPLIED.sql'), false);

const exposure = read('docs/v2/s4-manager-mode/02-activate-exposure.UNAPPLIED.sql');
assert.equal(exposure.includes('audit_logs_select_manager'), true);
assert.equal(exposure.includes('supabase_realtime'), true);

const publicApi = read('supabase/functions/public-api/index.ts');
assert.equal(publicApi.includes('PUBLIC_PRODUCT_FIELDS'), true);
assert.equal(publicApi.includes('cost, price'), false);
assert.equal(publicApi.includes('stripFinancial'), true);

const foundation = read('docs/v2/s3-manager-mode/02-foundation.UNAPPLIED.sql');
assert.equal(foundation.includes("p_row - 'cost'"), false);
assert.equal(foundation.includes("'price', p_row -> 'price'"), true);

