# Club inventory allocation

This package is unapplied. Do not copy it into `supabase/migrations`. Do not run it on production until review and a current recovery point exist.

Mlaiko remains the authoritative inventory source. Physical stock stays `products.quantity`. Reserved stock stays `products.quantity_reserved`. Available stock is `quantity - quantity_reserved`. Club allocations and supplier-return reservations share that reserved counter.

## Files

| File | Purpose |
| --- | --- |
| `01-preflight.READONLY.sql` | Catalog checks. No writes. |
| `02-migration.UNAPPLIED.sql` | Add reserved stock, club allocations, allocate/release/fulfill RPCs, and the reserved-stock guard. |
| `03-verify.READONLY.sql` | Post-apply checks. No writes. |
| `04-rollback.UNAPPLIED.sql` | Remove this package when no club allocation row exists. |
| `05-isolated.TEST.sql` | Isolated verification. Not for production. |
| `06-isolated.FIXTURE.sql` | Disposable schema for the isolated run. |
| `07-isolated.SUPPLIER.FIXTURE.sql` | Disposable supplier-return tables for coexistence checks. |
| `08-isolated.SUPPLIER.TEST.sql` | Isolated supplier-return coexistence. Not for production. |

## Contract

- `GET /in-stock` keeps `physical_quantity` as on-hand units.
- `available_to_reserve` is `quantity - quantity_reserved` when the tire specification is verified. Otherwise it is `null`.
- Incoming quantity stays non-reservable.
- `POST /allocations` holds physical units. Quantity is 1, 2, or 4. Pool is `physical`.
- The club allocation request stores `agreed_package_total_ils`, the payable package total after any eligible club discount. The amount must be a non-negative agora value and cannot exceed the catalog package total at reservation.
- The same idempotency key returns the same allocation. A second key cannot take the same units. The same key with a different payable amount is a conflict.
- `POST /allocations/{allocation_id}/release` is idempotent and restores available stock without changing physical quantity.
- Fulfillment is `fulfill_club_allocation_sale`. It records the stored agreed package total, then decreases physical quantity and reserved quantity together. A later catalog price change does not rewrite the agreed sale. Catalog retail stays unchanged.
- Fulfillment does not accept a client sale price.
- Normal employee sales, adjustments, supplier returns, and other quantity decreases cannot consume reserved units.
- Club allocate and release run only through the club API key. The key's business is the only business those calls can touch.
- Purchase cost stays off the club API. Manager Mode cost gates are unchanged.

## Isolated sequence

1. Run `01-preflight.READONLY.sql` on the isolated copy.
2. Apply `02-migration.UNAPPLIED.sql` on the isolated copy only.
3. Run `03-verify.READONLY.sql`.
4. Run `05-isolated.TEST.sql`.
5. Run the concurrent last-set allocate check, then the supplier-return coexistence files.
6. Apply `04-rollback.UNAPPLIED.sql` only if the isolated change must be reversed.

## Apply order notes

- Apply after the production quantity lock so `quantity_reserved` is not writable by authenticated clients.
- Deploy `supabase/functions/club-api` only after this migration. The in-stock read fails closed if `quantity_reserved` is missing.
- If supplier-return reservation is applied later, that package reuses `quantity_reserved` when this package already created it.
- If S8 sale-price SQL is applied after this package, rebase the sale bodies so they still cannot consume reserved units. The table guard remains the hard stop.
