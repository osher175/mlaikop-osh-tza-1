# P0 PT409 hotfix — test results

No production SQL, production RPC, connection termination, service restart, or compute change was run. The database `p0_pt409_hotfix` was created on local PostgreSQL 15, exercised, and dropped.

## Isolated database

Harness: `scripts/p0-pt409-hotfix.mjs`. Load order: local roles, `scripts/s42b2-catalog-fixture.sql`, `scripts/s42b2-production-baseline.sql`, `docs/v2/s42b2/02-migration.UNAPPLIED.sql`, `docs/v2/s42b3/01-preflight.READONLY.sql`, one specification row, `docs/v2/s42b3/02-migration.UNAPPLIED.sql`, then `docs/v2/s42b3/03-verify.READONLY.sql`.

| Check | Result |
| --- | --- |
| S4.2B.3.2 verify against the deployed bodies | PASS. The four exact fingerprints matched the production baseline before the hotfix. |
| `01-preflight.READONLY.sql` on that baseline | `PREFLIGHT PASS` |
| `02-hotfix.UNAPPLIED.sql` | Applied only after the baseline gate. |
| Current manufacturer correction (`expected` Michelin, requested Falken) | Brand became Falken. Quantity stayed unchanged. |
| Stale manufacturer correction | `PT409`, message `manufacturer changed before correction`. Brand stayed Michelin. Quantity and `product_tire_spec_events` count stayed unchanged. |
| Stale technical confirmation | `PT409`, message `specification changed before confirmation`. Width stayed 225. Verification state did not become verified. |
| Current technical confirmation | Verification state `verified`, `verified_by` recorded, width stayed 225. |
| Stale performance confirmation | `PT409`, same confirmation message. Wet grip stayed `A`. Performance verification did not become verified. |
| Legacy `verify_product_tire_spec` with a mismatched timestamp | `PT409`, message `specification or brand changed before verification`. Verification state stayed unchanged. |
| Outsider manufacturer correction | `42501` |
| Cross-business technical confirmation | `42501` |
| Legacy verification of a missing product | `42501`, message `access denied` |
| Anonymous manufacturer correction | `42501` |
| `03-verify.READONLY.sql` | `VERIFY PASS` |
| Shipped `06-targeted-termination.UNAPPLIED.sql` | Raised `termination refused: approval is withheld`. No backend was terminated. |
| Suite marker | `P0_PT409_PASS` |

New fingerprints confirmed by `03`:

| Function | Exact | B.4 whitespace |
| --- | --- | --- |
| `confirm_product_tire_specification_at` | `00142cd6a99b837ae859be72b6a02c97` | `92e3587a5bb25c2d1f918cd8cc4e3b8e` |
| `confirm_product_tire_performance_at` | `9aa915a32129573118b807f4ded8f18b` | `47374a13083643f41b1950f4fd81d5e2` |
| `catalog_set_product_manufacturer_at` | `e32230bb572a56d2af3897e4933fc53c` | `8a9b6fb962941d2978712bef6c9a8ca0` |
| `verify_product_tire_spec` | `88af21a9810eaff490ccd1c5fe4e925d` | `0c05190934072cb24425ad35c30985a5` |

## Client checks

`node --experimental-strip-types --test` on `src/lib/catalog/catalogIdentity.test.ts`, `src/lib/catalog/catalogQuery.test.ts`, `src/lib/catalog/tireCatalog.test.ts`, and `src/lib/v2/importOrderWizard.test.ts`: 21 passed, 0 failed.

The catalog assertions cover `PT409` and `40001` mapping to `המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.`, no reconcile on those errors, no uncertain hold for those errors, a second save of the same product staying blocked, a different product being allowed, a timeout staying uncertain, and Save and Next not advancing when the save returns false.

`npx tsc -p tsconfig.app.json --noEmit` exited 0. `npx vite build` completed in 27.89s.

## Not measured

No isolated PostgREST process exists in this workspace, and none was created. A stale call was one PostgreSQL statement that raised `PT409` and ended. HTTP 409 and PostgREST's internal transaction count were not measured. The unbounded `40001` loop was not reproduced. The editor was not clicked in a browser, because that path would call the configured API. PostgREST version remains unknown.
