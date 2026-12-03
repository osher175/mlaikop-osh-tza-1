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
- Do not treat nearby timestamps as the same event. HI.1 links a future product audit to a movement only when the movement insert sets `mlaiko.inventory_action_id` before the product update. Receipts do that. `reverse_inventory_action` updates the product before it inserts the reversal, so that audit row does not carry the reversal id. The reversal row carries `reverses_action_id`.
- A missing quantity, cost, barcode, brand, category, or supplier is missing. It is not zero and it is not the current value.
- Include archived products and products that were deleted before archival existed. Archived rows stay in `products` with `archived_at` set. Their `inventory_actions` rows stay attached to the same product id.
- Coverage comes from `products`, `inventory_actions`, `audit_logs`, and `product_cost_events` together. One source does not replace the others.
- Current name, brand, category, and supplier on the product row are current metadata. A value is historically verified only when an audit snapshot or another event recorded it at the time.
- `products.cost` is the current cost. `product_cost_events` records changes after HI.1 is applied, with previous cost, new cost, source, time, and the purchase or receipt reference when the writer supplied one. Older cost evidence remains only where `audit_logs` or `purchase_unit_ils` / `cost_snapshot_ils` already stored it. HI.1 does not copy the current cost backward.
- There is no migration baseline row. Absence of a cost event means the change was not observed after the migration.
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

`quantity_before` and `quantity_after` are filled for a new row when the insert supplies them or `reference_meta` contains `stock_before` / `stock_after`. Quick sale and legacy sale do not yet supply either, so those new rows can still have a null span. Do not invent the span from the product’s current quantity, because some writers change the product before inserting the movement.

## Active catalog

`archived_at` null means the product is active. Archive keeps the id, the recorded quantity, and the movements. It does not write the quantity off. Positive stock left on an archived product is frozen recorded stock. Returning it, adjusting it, or writing it off needs an explicit later operation. Supplier-return search can still find the archived product. Customer returns start from the movement journal, which still resolves the product by id. New sales of an archived product are rejected. Purchase receipt of a product already on an order still posts.

## Security

`archive_product` reads the business from the product row and requires an active member with write access. Anonymous clients cannot execute it. Application deletes are blocked by a before-delete trigger. `product_cost_events` can be read by a member of that business and cannot be updated or deleted by application roles.
