# HI.2 handoff — historical reconstruction

HI.2 Historical Inventory Reconstruction has a local book engine at `src/lib/v2/historicalInventoryReconstruction.ts`, version hi2.4. It has been run on the owner's unchanged evidence export. It is not deployed and it does not replay HI.1. Audit cost keys keep the difference between an absent field, an explicit null, and a value, including zero. An explicit null is the cost that was stored. A later number is not carried back across that null. A missing required evidence source blocks reconstruction. An optional missing source is an explicit limitation. `inventory_lots` rows are current receipt balances and acquisition prices, not historical recorded product costs. The report screen and Excel export are HI.3. They read this report and do not reconstruct again.

HI.1 Historical Inventory Preservation was manually applied and structurally verified in production on 9 December 2026. The record is `docs/v2/HI1-production-closeout.md`. Do not run the HI.1 migration or its rollback again.

HI.1 preserves product identity, movement rows, and future cost evidence. It does not reconstruct stock, build Excel, or add a reporting screen. The notes below stay in force for HI.2.

The measured 31 December 2025 book reconstruction for the exported business is a result, not a production constant. Do not hardcode these counts:

- 514 historical products
- 503 supported quantities: 354 positive, 149 zero, 0 negative
- 11 unresolved quantities
- 1,686 supported positive units
- 113 supported historical costs
- 247 products with a supported value, of which 53 have a nonzero value and 194 have value zero
- 256 positive-quantity products, and 1,375 positive units, with no recorded historical cost
- ILS 80,760 known partial subtotal excluding VAT
- No estimated valuation

ILS 79,427 of that subtotal uses the latest cost recorded before the cutoff. ILS 1,333 is two products whose first audit after the cutoff records the old cost, and no earlier cost was stored. That prior cost is the existing cost rule. Forty-five further positive quantities have a recorded zero from that same prior-cost rule, so their value is zero. The partial subtotal is not the complete inventory value.

A saved product quantity is the cutoff quantity when the last integer quantity before the cutoff equals the first integer old quantity at or after it. Movements between those saved states are not applied again. When no later quantity audit exists, the saved quantity is used only if it equals the current quantity and any later movement is absent or is the single ledger echo of that save. When no integer quantity was saved before the cutoff, the first integer old quantity at or after the cutoff is used only if no movement is timestamped between the cutoff and that audit. A quantity-changing audit with no equal movement is a direct edit. Products with no quantity audit keep the movement reconstruction. These rules produced 52 movement reconstructions, 446 audit anchors, and 5 direct edits.

## HI.3 report contract

HI.3 reads `ReconstructionReport` from `src/lib/v2/historicalInventoryReconstruction.ts` and does not recompute quantities. The screen is `/reports/historical`. Excel is built from the report already on screen. The evidence call is `docs/v2/historical-inventory-report.UNAPPLIED.sql`. Those three functions were installed and structurally verified in production on 9 December 2026. Functional production acceptance is not claimed.

Each historical row carries `quantityOutcome` (`supported_positive`, `supported_zero`, `supported_negative`, `estimated`, `conflicting`, `unknown`), `reconstructionMethod` (`movement_reconstruction`, `audit_anchor`, `direct_edit`, `unresolved`), and `valuationOutcome` (`supported_nonzero`, `supported_zero`, `quantity_known_cost_unresolved`, `cost_known_quantity_unresolved`, `both_unresolved`, `estimated`). Quantities and money are decimal strings. `summary.quantityClassification`, `summary.reconstructionMethods`, and `summary.valuationClassification` are mutually exclusive and each sums to the historical product population. `summary.supportedPositiveUnits` is a unit count, separate from the product counts. `summary.knownSubtotalExVat` is the partial book value. `limitations` states source gaps and, when they apply, the missing physical count, unavailable backdated-movement detection, partial valuation, historical cost gaps, and unresolved quantity attribution. `kind` remains `book_reconstruction`.

## Boundaries

- End of a day, month, or year is an exclusive boundary at the start of the next period. A year report includes rows before the business-local start of the next year and excludes that instant.
- Convert the business-local boundary to UTC with DST support. `Asia/Jerusalem` is the current business zone. Do not treat a fixed offset as the zone.
- `inventory_actions.timestamp` and `audit_logs.timestamp` are the system recording times. They are not a business-effective date. A separate effective date needs its own owner approval. HI.1 does not add backdating.
- Recorded history and physical or accounting history are different. A row proves what the system stored at `timestamp`. It does not by itself prove when the goods moved.

## Evidence

- Forward and backward totals can match while evidence is still missing or wrong. Equality is not proof.
- Do not drop an audit row because the two totals match.
- Do not treat nearby timestamps as the same event. A future product audit carries a movement id only when that movement insert sets `mlaiko.inventory_action_id` before the product update. Receipts, quick sale, legacy sale, and `reverse_inventory_action` insert the movement before the stock update. The reversal row also carries `reverses_action_id`.
- A missing quantity, cost, barcode, brand, category, or supplier is missing. It is not zero and it is not the current value.
- A product that existed at the historical cutoff stays in the official population even if it was later archived or deleted. Archived rows stay in `products` with `archived_at` set. Their movements stay attached to the same product id. Products deleted before archival existed have to be recovered from `audit_logs` and surviving movement rows.
- Coverage comes from `products`, `inventory_actions`, `audit_logs`, and `product_cost_events` together. One source does not replace the others.
- Current name, brand, category, and supplier on the product row are current metadata. A value is historically verified only when an audit snapshot or another event recorded it at the time.
- `products.cost` is the current cost. `product_cost_events` records an explicit `migration_baseline` for each product that existed when the migration ran, then later `observed_change` rows. The baseline stores the cost on the product at the migration timestamp, including a null missing cost and a real zero. It is not an acquisition cost and it must not be used as the cost before that timestamp. A later purchase or edit adds an `observed_change` and leaves the baseline row unchanged. Older cost evidence remains only where `audit_logs` or `purchase_unit_ils` / `cost_snapshot_ils` already stored it. Missing historical acquisition costs stay missing.
- Leave an unexplained negative balance negative. Do not turn it into zero without an event that shows the stock was set to zero.
- Every query, subquery, join, and helper filters by the authorized business. A business id from the client is not authorization.

## Movement signs already stored

Do not apply a blanket absolute-value rule.

- `execute_inventory_transaction` stores the caller’s signed `quantity_changed`.
- Legacy and quick sales store a negative sale quantity.
- A supplier return stores a negative `return` quantity.
- A customer return stores a positive quantity when the unit goes back to stock, and zero when it does not.
- A purchase receipt stores a positive quantity and puts the actual unit cost in `purchase_unit_ils` when that cost exists. A missing actual cost stays null.
- A reversal stores its own signed quantity and `reverses_action_id`. HI.1 does not rewrite older rows. Some older `remove` rows are positive. That sign is historical evidence, not a value to normalize in place.

New quick sales, legacy sales, reversals, receipts, and `execute_inventory_transaction` rows store `quantity_before` and `quantity_after` from the quantity locked in that transaction. `quantity_after` must equal `quantity_before` plus the signed `quantity_changed`. Customer returns, supplier returns, and stock adjustments already store `stock_before` / `stock_after` in `reference_meta`, and the insert trigger copies that span. A direct quantity edit and the initial product insert keep before and after on the product audit. They do not create a second movement. Rows written before this migration keep a null span. Do not invent that span from the product’s current quantity, and do not rewrite those rows.

## Active catalog

`archived_at` null means the product is active. A product can be archived only when its recorded quantity is exactly zero and it has no outstanding purchase quantity, open import quantity, or discovered reservation. Positive and negative quantities are rejected. The archive does not write stock off, cancel an order, or release a reservation. The operator uses the existing stock adjustment or supplier return before archiving. The product id, movements, costs, and audit rows stay.

A movement that changes quantity is rejected while the product is archived, including a customer restock and a reversal. A damaged return with a zero quantity change can still be recorded. Putting units back requires an owner decision to reactivate the product first. HI.1 installs `reactivate_product` for that decision. HI.2 does not add another reactivation path.

An active-catalog filter is a display filter. Official unfiltered inventory totals include every product that belonged to the business at the cutoff, including products later archived or deleted. A screen that hides archived rows must not replace that total.

Current name, brand, category, supplier, and `products.cost` stay separate from the historical snapshot and from the migration baseline. Supplier-return search can still find an archived product by identity. Sale and purchase selectors stay on the active catalog. An open purchase commitment blocks archival, so a receipt is not posted onto a product that has already left the active catalog.

## Security

`archive_product` reads the business from the product row and requires an active member with write access. Anonymous clients cannot execute it. Application deletes are blocked by a before-delete trigger. `product_cost_events` can be read by a member of that business and cannot be updated or deleted by application roles.
