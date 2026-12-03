import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { archiveMigrationPending } from './archivedProduct.ts';

assert.equal(archiveMigrationPending({ code: '42703', message: 'column products.archived_at does not exist' }), true);
assert.equal(archiveMigrationPending({ code: 'PGRST204', message: 'Could not find the archived_at column of products in the schema cache' }), true);
assert.equal(archiveMigrationPending({ code: '42501', message: 'permission denied for table products' }), false);
assert.equal(archiveMigrationPending({ code: 'PGRST202', message: 'Could not find the function public.other()' }), false);
assert.equal(archiveMigrationPending(new Error('network down')), false);

const inventory = readFileSync(new URL('../../components/v2/inventory/InventoryV2.tsx', import.meta.url), 'utf8');
const hookAt = inventory.lastIndexOf('useMemo(');
const earlyReturnAt = inventory.indexOf('if (businessContext === null)');
assert.equal(hookAt > 0 && hookAt < earlyReturnAt, true);
console.log('archive readiness assertions passed');
