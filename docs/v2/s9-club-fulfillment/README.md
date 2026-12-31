# S9 Club reservation fulfillment

The original S9 package and the catalog-price follow-up were applied and verified by the owner. Do not copy these files into `supabase/migrations`. Do not reapply either package.

An allocated Club hold is inventory only. Employee fulfillment requires a trusted Club ready snapshot after reservation and appointment approval. Amounts are integer agorot. The stored agreed package total is the sale gross even if the catalog price later changes or is removed.

## Files

| File | Purpose |
| --- | --- |
| `01-preflight.READONLY.sql` | Catalog checks. No writes. |
| `02-migration.UNAPPLIED.sql` | Ready snapshot, settlement receipt, list/fulfill RPCs, reverse-sale block, reserved-stock projection. |
| `03-verify.READONLY.sql` | Post-apply checks. No writes. |
| `04-rollback.UNAPPLIED.sql` | Restore the previous fulfill signature when no ready, fulfilled, or settlement row exists. |
| `05-isolated.TEST.sql` | Isolated verification. Not for production. |
| `06-isolated.OVERLAY.sql` | Disposable seller and sale fixtures for the isolated run. |
| `07-sale-catalog-patch-preflight.READONLY.sql` | Follow-up preflight after the applied S9 package. No writes. |
| `08-sale-catalog-patch.UNAPPLIED.sql` | Follow-up patch so Club fulfillment can sell when the catalog price is missing. |
| `09-sale-catalog-patch-verify.READONLY.sql` | Follow-up verification. No writes. |
| `10-sale-catalog-patch-rollback.UNAPPLIED.sql` | Restore the unconditional catalog-price check. |

## Contract

- `POST /allocations/{allocation_id}/ready` is Club-backend only. It stores the reservation identity, agreed total, verified deposit, remaining balance, approved appointment, and minimal customer and vehicle display.
- `GET /allocations/{allocation_id}` returns fulfillment and settlement receipts. It does not expose cost or profit.
- `list_ready_club_allocations` returns only ready, fulfillable reservations to authenticated writers.
- `fulfill_club_allocation_sale` requires a ready allocation, an active seller, and explicit remaining-balance confirmation. It writes one sale and one settlement receipt in the same transaction.
- A zero remaining balance creates the sale and settlement without a fictional payment.
- Ordinary `reverse_quick_sale` refuses a fulfilled Club allocation.
- Physical stock stays `products.quantity`. Ordinary sale availability is `quantity - quantity_reserved`.

## Isolated sequence

1. Run `01-preflight.READONLY.sql` on the isolated copy.
2. Apply the existing club allocation package, then `02-migration.UNAPPLIED.sql` on the isolated copy only.
3. Run `03-verify.READONLY.sql`.
4. Run `node scripts/run-s9-club-fulfillment-isolated.mjs`.

The production packages were applied by the owner. Do not reapply them from this repository.
