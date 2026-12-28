# S8 sales price flexibility and manager cost visibility

This package is unapplied. Do not copy it into `supabase/migrations`. Do not run it on production until review and a current recovery point exist.

Employees currently sell only at catalog retail. This package lets a cashier charge a different actual sale price, higher or lower, while the stored catalog price stays unchanged. Revenue, VAT, discount, seller attribution, and cost snapshots continue to use the existing sale contracts.

Manager cost visibility stays on the existing elevated read path. Employee inventory APIs continue to omit purchase cost.

## Files

| File | Purpose |
| --- | --- |
| `01-preflight.READONLY.sql` | Catalog checks. No writes. |
| `02-migration.UNAPPLIED.sql` | Allow actual sale prices on `complete_quick_sale` and `record_legacy_sale`. |
| `03-verify.READONLY.sql` | Post-apply checks. No writes. |
| `04-rollback.UNAPPLIED.sql` | Restore the live sale RPCs that reject employee price overrides. |
| `05-isolated.TEST.sql` | Isolated verification checklist. Not for production. |

## Contract

- Catalog retail remains the default charged price.
- A signed-in business writer may enter a different actual sale price or line total. Standard numeric validation stays in place.
- `products.price` is not updated by a sale.
- `list_unit_gross` still has to match the current catalog price.
- VAT stays 18%. Unknown cost stays unknown. Zero cost stays zero.
- Seller attribution stays required on quick sale.
- Catalog price edits stay on the manager editor RPC.
- Purchase cost stays hidden unless `manager_session_is_valid` is true.

## Isolated sequence

1. Run `01-preflight.READONLY.sql` on the isolated copy.
2. Apply `02-migration.UNAPPLIED.sql` on the isolated copy only.
3. Run `03-verify.READONLY.sql`.
4. Run the isolated API tests for the 250 to 220 sale, catalog price stability, seller profitability, catalog write denial, and cost exposure by role.
5. Apply `04-rollback.UNAPPLIED.sql` only if the isolated change must be reversed.
