import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';

const read = (path: string) => readFileSync(path, 'utf8');

const foundation = read('docs/v2/s3-manager-mode/02-foundation.UNAPPLIED.sql');
const activate = read('docs/v2/s3-manager-mode/03-activate.UNAPPLIED.sql');
const rollback = read('docs/v2/s3-manager-mode/05-rollback.UNAPPLIED.sql');
const preflight = read('docs/v2/s3-manager-mode/01-preflight.READONLY.sql');
const verify = read('docs/v2/s3-manager-mode/04-verify.READONLY.sql');
const isolated = read('docs/v2/s3-manager-mode/06-isolated.TEST.sql');
const publicApi = read('supabase/functions/public-api/index.ts');
const clubApi = read('supabase/functions/club-api/index.ts');
const pinManage = read('supabase/functions/manager-pin-manage/index.ts');
const apiKeys = read('supabase/functions/api-keys-manage/index.ts');
const historical = read('supabase/functions/historical-inventory-report/index.ts');
const retailIq = read('supabase/functions/retail-iq-api/index.ts');

assert.equal(existsSync('supabase/migrations/02-foundation.UNAPPLIED.sql'), false);
assert.equal(existsSync('supabase/migrations/03-activate.UNAPPLIED.sql'), false);
assert.equal(foundation.includes('UNAPPLIED'), true);
assert.equal(activate.includes('UNAPPLIED'), true);
assert.equal(rollback.includes('UNAPPLIED'), true);
assert.equal(preflight.includes('READONLY'), true);
assert.equal(verify.includes('READONLY'), true);
assert.equal(verify.includes("has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT')"), true);
assert.equal(isolated.includes('NOTRUN'), true);
assert.equal(isolated.includes('Do not run on production'), true);

assert.equal(foundation.includes("p_pin !~ '^\\d{6}$'"), true);
assert.equal(foundation.includes("p_new_pin !~ '^\\d{6}$'"), true);
assert.equal(foundation.includes('extensions.gen_random_bytes(32)'), true);
assert.equal(foundation.includes('token_hash'), true);
assert.equal(foundation.includes('auth_session_id'), true);
assert.equal(foundation.includes("interval '5 minutes'"), true);
assert.equal(foundation.includes('manager_pin_set_verified'), true);
assert.equal(foundation.includes('GRANT EXECUTE ON FUNCTION public.manager_pin_set_verified(uuid, uuid, text) TO service_role;'), true);
assert.equal(foundation.includes('GRANT EXECUTE ON FUNCTION public.manager_pin_set_verified(uuid, uuid, text) TO authenticated'), false);
assert.equal(foundation.includes('operational_inventory_products_page'), true);
assert.equal(foundation.includes('p_search_terms text[]'), true);
assert.equal(foundation.includes('user_uuid = auth.uid()'), true);
assert.equal(foundation.includes("status = 'pending'"), true);
assert.equal(foundation.includes("role = 'OWNER'"), true);
assert.equal(foundation.includes('CREATE OR REPLACE FUNCTION public.inventory_products_page'), false);
assert.equal(foundation.includes('CREATE OR REPLACE FUNCTION public.complete_quick_sale'), false);

assert.equal(activate.includes('operational_inventory_row'), true);
assert.equal(activate.includes('catalog price required'), true);
assert.equal(activate.includes('price override rejected'), true);
assert.equal(activate.includes('v_price := v_list'), true);
assert.equal(activate.includes('v_sale_total := round(v_price * p_quantity, 2)'), true);
assert.equal(activate.includes('manager_require_session'), true);
assert.equal(activate.includes("restrict_browser_select('public.products', ARRAY['anon', 'authenticated'], ARRAY['cost'])"), true);
assert.equal(activate.includes('REVOKE SELECT ON TABLE %s FROM %I'), true);
assert.equal(activate.includes('product_cost_events_select_manager'), true);
assert.equal(activate.includes('manager_products_browser_write'), true);
assert.equal(activate.includes('p_search_terms text[]'), true);
assert.equal(activate.includes('p.archived_at IS NULL'), true);
assert.equal(activate.includes('manager_mode_restrict'), true);
assert.equal(activate.includes('save_purchase_order_batch'), true);
assert.equal(activate.includes('get_top_sales_by_dimension'), true);
assert.equal(activate.includes('import_order_delete'), true);
assert.equal(activate.includes('record_customer_return'), true);
assert.equal(activate.includes('REVOKE SELECT ON public.product_cost_events FROM authenticated'), false);
assert.equal(activate.includes('REVOKE SELECT ON public.purchase_orders'), false);

assert.equal(rollback.includes('DROP TABLE IF EXISTS public.manager_pin_settings'), true);
assert.equal(rollback.includes('CREATE OR REPLACE FUNCTION public.complete_quick_sale'), true);
assert.equal(rollback.includes('GRANT SELECT ON public.products TO anon, authenticated'), true);
assert.equal(rollback.includes('DROP POLICY IF EXISTS manager_mode_restrict ON public.import_costs'), true);
assert.equal(rollback.indexOf('DROP POLICY IF EXISTS manager_mode_restrict ON public.product_cost_events') < rollback.indexOf('DROP FUNCTION IF EXISTS public.manager_session_is_valid'), true);
assert.equal(rollback.includes('DROP POLICY IF EXISTS audit_logs_select_manager ON public.audit_logs'), true);
assert.equal(rollback.includes('CREATE OR REPLACE FUNCTION public.save_purchase_order_batch'), true);

assert.equal(publicApi.includes('keyRow.scope && keyRow.scope !== "public"'), true);
assert.equal(clubApi.includes('.select("id, name, image, quantity, price, updated_at, brand_id, brands:brand_id(id,name), archived_at")'), true);
assert.equal(retailIq.includes('keyRow.scope !== "retail_iq"'), true);
assert.equal(pinManage.includes('signInWithPassword'), true);
assert.equal(pinManage.includes('manager_pin_set_verified'), true);
assert.equal(pinManage.includes('console.log'), false);
assert.equal(apiKeys.includes('Manager elevation required'), true);
assert.equal(apiKeys.includes('x-mlaiko-manager-token'), true);
assert.equal((apiKeys.match(/Manager elevation required/g) ?? []).length >= 5, true);
assert.equal(historical.includes('x-mlaiko-manager-token'), true);

assert.equal(existsSync('docs/v2/s3-manager-mode/live-baseline/13_inventory_products_page_6arg.sql'), true);
assert.equal(existsSync('docs/v2/s3-manager-mode/live-baseline/19_complete_quick_sale_5arg.sql'), true);
assert.equal(existsSync('docs/v2/s3-manager-mode/live-baseline/80_save_purchase_order_batch.sql'), true);
