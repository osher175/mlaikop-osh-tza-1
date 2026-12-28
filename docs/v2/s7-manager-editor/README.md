# S7 Manager Mode product editor correction

This package is unapplied. Do not copy it into `supabase/migrations`. Do not run it on production until review and a current recovery point exist.

The product editor currently writes `products` and `product_tire_specs` from the browser. After Manager Mode activation those product writes fail closed. This package moves the shared editor save onto one manager-gated RPC and closes leftover catalog mutation paths that skipped manager elevation.

## Files

| File | Purpose |
| --- | --- |
| `01-preflight.READONLY.sql` | Catalog checks. No writes. |
| `02-migration.UNAPPLIED.sql` | Editor RPC, manager gates, revoke browser spec/threshold writes. |
| `03-verify.READONLY.sql` | Post-apply checks. No writes. |
| `04-rollback.UNAPPLIED.sql` | Restore previous catalog mutation grants and drop the editor RPC. |
| `05-isolated.TEST.sql` | Isolated verification checklist. Not for production. |

## Contract

- `manager_save_product_editor` requires `manager_require_session`, an authenticated business member with write access, and a product that belongs to that business.
- One call saves product details, manufacturer, threshold, technical specifications, performance ratings, and optional technical or performance confirmation.
- Quantity stays on the existing inventory RPCs. Purchase cost stays on `set_product_purchase_cost`.
- Spec and verification writes still go through the existing catalog guards, so audit history and verification invalidation stay in place.
- Browser `INSERT`/`UPDATE`/`DELETE` on `product_tire_specs` and `product_thresholds` are revoked. `SELECT` remains.
- Existing manufacturer, confirmation, and catalog registration RPCs now also require a manager session.
- `complete_quick_sale` stays available to operational employees.

## Isolated sequence

1. Run `01-preflight.READONLY.sql` on the isolated copy.
2. Apply `02-migration.UNAPPLIED.sql` on the isolated copy only.
3. Run `03-verify.READONLY.sql`.
4. Run the isolated API tests for valid, missing, and expired manager sessions, cross-business access, and every editor save path.
5. Apply `04-rollback.UNAPPLIED.sql` only if the isolated correction must be reversed.
