# S3 Manager Mode backend package

This package is unapplied. Do not copy it into `supabase/migrations`. Do not run it on production until review, a current recovery point, and the S4 frontend are ready.

Live production function bodies in `live-baseline/` are the source of truth. Older local migrations were not used to replace deployed sale or search contracts.

## Files

| File | Purpose |
| --- | --- |
| `01-preflight.READONLY.sql` | Catalog checks. No writes. |
| `02-foundation.UNAPPLIED.sql` | Additive PIN, elevation, operational inventory RPCs, context bind, pending-only membership insert. Current app contracts stay in place. |
| `03-activate.UNAPPLIED.sql` | Deny-by-default activation. Apply only with S4. |
| `04-verify.READONLY.sql` | Post-apply checks. No writes. |
| `05-rollback.UNAPPLIED.sql` | Restore captured live bodies and drop Manager Mode objects. |
| `06-isolated.TEST.sql` | Isolated verification checklist. Not for production. |
| `live-baseline/` | Production function definitions captured for this package. |

## Elevation architecture

- Six-digit PIN, bcrypt via `extensions.crypt`.
- PIN hash and session rows are revoked from `anon` and `authenticated`.
- Unlock returns a 32-byte token once. Only the SHA-256 hash is stored.
- The session is bound to `auth.uid()`, business id, JWT `session_id`, and possession of the token.
- Client device identifiers are ignored.
- Failed attempts lock that user for 15 minutes after five failures. Creating a new browser session does not reset the user lock.
- Inactivity expiry is five minutes and is enforced on the server.
- Manual lock revokes the current auth-session elevation immediately.
- PIN setup and recovery go through `manager-pin-manage`, which re-checks the owner password, then calls `manager_pin_set_verified` as service role.
- Reload or application restart does not restore elevation, because the token is not stored in the database in recoverable form and S4 must keep it in memory only.

## Coordinated deployment with S4

1. Confirm a current physical backup. PITR is unverified. Establish a recovery point immediately before activation.
2. Run `01-preflight.READONLY.sql`. Also confirm live Storage policy names for `import-documents` and `supplier-invoices`.
3. Apply `02-foundation.UNAPPLIED.sql`. The current production application continues to use the existing inventory and sale contracts.
4. Deploy the S4 frontend. It must call the operational inventory RPCs, send `x-mlaiko-manager-token` only while elevated, keep that token in memory, and stop selecting cost columns.
5. Apply `03-activate.UNAPPLIED.sql`.
6. Deploy Edge Functions: `manager-pin-manage`, `public-api`, `api-keys-manage`, `historical-inventory-report`. Club API stays unchanged.
7. Run `04-verify.READONLY.sql` and the isolated tests on a non-production copy.
8. If activation fails, apply `05-rollback.UNAPPLIED.sql` and restore the previous frontend.

Do not apply activation before S4. After activation, `select('*')` on `products` fails because `cost` is no longer a browser column grant.

Do not deploy the Edge Function changes before S4. `api-keys-manage` requires the manager token after that deploy.

## Recovery point

A daily physical backup exists. PITR availability has not been confirmed. Before production activation, take a fresh backup or snapshot and record its timestamp. Activation is one transaction per file. A failed precondition rolls that file back.

## S4 frontend requirements

- Default operational navigation: Inventory and Sales only.
- Inventory and sale search use `operational_inventory_products_page` or the activated `inventory_products_page`, and must not read `cost`.
- Stop `select('*')` on `products`, `sale_lines`, `sale_transactions`, and `inventory_actions`.
- Sale confirmation may omit prices. If prices are sent, they must match the catalog. The server charges the catalog price.
- Missing catalog price and missing cost show a manager-required state without displaying cost. The current client-side `costComplete` gate must stop reading cost.
- Manager unlock keeps the token in memory. Reload or restart returns to operational mode.
- Five-minute inactivity calls `manager_pin_lock`. Activity calls `manager_pin_touch`.
- On lock, clear React Query caches and sale drafts that contain cost.
- Manager screens that need cost must call manager-aware RPCs or send the token header on table reads that remain granted.
- PIN setup UI collects the owner password and never stores the PIN.
- Forward `x-mlaiko-manager-token` to `historical-inventory-report` and `api-keys-manage`.
- The Supabase client must send the manager token as a request header so PostgREST exposes it to `request.headers`.

## Remaining exposure to verify before production activation

- GraphQL hosted endpoint enablement was not in the catalog export. Column revokes still apply if GraphQL is enabled.
- Realtime publication membership was not in the catalog export. Confirm `products` and cost tables are not published with full rows.
- Storage policy names were taken from local migrations. Activation updates a Storage policy only when that live name exists.
- `public-api` still returns cost to a public-scoped key. Club-scoped and retail_iq-scoped keys are rejected by `public-api`.
- Membership helpers still disagree: `is_business_member`, `is_active_business_actor`, and `can_access_business_analytics` are not unified in this package.
- `audit_logs.details` may contain historical product snapshots. That table was left on its existing tenant policies.
- `import_quantity_in_transit` remains a quantity-only member read and does not return cost.
