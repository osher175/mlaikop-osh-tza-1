# HI.2 handoff — historical reconstruction

HI.1 preserves product identity, movement rows, and future cost evidence. It does not reconstruct stock, build Excel, or add a reporting screen. The notes below correct the planning document before that work starts.

The 31 December 2025 report is a provisional regression benchmark for one business. It is not a production constant and must not be hardcoded:

- 514 products evaluated
- 359 products with positive inventory
- 1,696 units
- 155 zero-stock products
- 38 positive-stock products with documented historical costs
- ILS 66,223 documented partial historical valuation
- ILS 245,345.08 partial current-cost estimate

A future difference is explained from evidence. Product ids, quantities, and corrections from that report stay out of production logic.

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

A movement that changes quantity is rejected while the product is archived, including a customer restock and a reversal. A damaged return with a zero quantity change can still be recorded. Putting units back requires an owner decision to reactivate the product first. That reactivation is not implemented.

An active-catalog filter is a display filter. Official unfiltered inventory totals include every product that belonged to the business at the cutoff, including products later archived or deleted. A screen that hides archived rows must not replace that total.

Current name, brand, category, supplier, and `products.cost` stay separate from the historical snapshot and from the migration baseline. Supplier-return search can still find an archived product by identity. Sale and purchase selectors stay on the active catalog. An open purchase commitment blocks archival, so a receipt is not posted onto a product that has already left the active catalog.

## Security

`archive_product` reads the business from the product row and requires an active member with write access. Anonymous clients cannot execute it. Application deletes are blocked by a before-delete trigger. `product_cost_events` can be read by a member of that business and cannot be updated or deleted by application roles.
