import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { QueryClient } from '@tanstack/react-query';
import {
  IDENTIFIED_CACHE_GAPS,
  clearSensitiveQueryCache,
  isSensitiveQueryKey,
  keepProtectedPayload,
} from './sensitiveQueryCache.ts';
import { clearManagerSession, elevateManagerSession } from './managerSession.ts';

const read = (path: string) => readFileSync(path, 'utf8');

for (const root of IDENTIFIED_CACHE_GAPS) {
  assert.equal(isSensitiveQueryKey([root, 'business']), true, root);
}

assert.equal(isSensitiveQueryKey(['summary-stats', 'user', 'business']), true);
assert.equal(isSensitiveQueryKey(['bi-analytics-real', 'business']), true);
assert.equal(isSensitiveQueryKey(['business', 'user']), false);
assert.equal(isSensitiveQueryKey(['v2-brands']), false);

const managerMode = read('src/hooks/useManagerMode.tsx');
assert.equal(managerMode.includes('clearSensitiveQueryCache'), true);
assert.equal(managerMode.includes('clearManagerSession()'), true);

const managerReads = read('src/lib/v2/managerReads.ts');
assert.equal((managerReads.match(/if \(!elevatedBusiness\(businessId\)\)/g) ?? []).length >= 6, true);

const employeeReport = read('src/lib/v2/employeeSalesReport.ts');
assert.equal(employeeReport.includes('if (!managerSessionSnapshot().elevated)'), true);

const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
const protectedPayload = { cost: 42, profit: 18 };

for (const root of IDENTIFIED_CACHE_GAPS) {
  client.setQueryData([root, 'biz'], protectedPayload);
}
client.setQueryData(['business', 'user'], { id: 'biz' });
client.setQueryData(['summary-stats', 'user', 'biz'], { monthlyProfit: 9 });
client.setQueryData(['bi-analytics-real', 'biz'], { metrics: { grossProfit: 7 } });

await clearSensitiveQueryCache(client);

for (const root of IDENTIFIED_CACHE_GAPS) {
  assert.equal(client.getQueryData([root, 'biz']), undefined, root);
}
assert.equal(client.getQueryData(['summary-stats', 'user', 'biz']), undefined);
assert.equal(client.getQueryData(['bi-analytics-real', 'biz']), undefined);
assert.deepEqual(client.getQueryData(['business', 'user']), { id: 'biz' });

for (const root of IDENTIFIED_CACHE_GAPS) {
  let release: (() => void) | undefined;
  const gate = new Promise<void>((resolve) => { release = resolve; });
  const pending = client.fetchQuery({
    queryKey: [root, 'late'],
    queryFn: async () => {
      await gate;
      return keepProtectedPayload(protectedPayload, { cost: null, profit: null });
    },
  }).catch(() => undefined);

  elevateManagerSession('biz', 'token', Date.now() + 60_000);
  clearManagerSession();
  await clearSensitiveQueryCache(client);
  release?.();
  await pending;

  const cached = client.getQueryData([root, 'late']) as { cost?: number | null } | undefined;
  assert.equal(cached?.cost ?? null, null, root);
  assert.notEqual(cached?.cost, 42, root);
}

clearManagerSession();
console.log('sensitiveQueryCache tests passed');
