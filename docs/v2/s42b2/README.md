# S4.2B.2 canonical tire catalog

This package is unapplied. It does not belong in `supabase/migrations` until it is approved. Do not run it against production from the repository, and do not query production to prepare it.

`docs/v2/import-upgrade/i2/03-catalog.UNAPPLIED.sql` is a different draft. Do not apply it as this foundation. Products remain the product catalog. Brands remain the manufacturer. No product is deleted, merged, renamed, or backfilled.

The financial reporting functions are not part of this package and are not modified.

## Execution order

1. `01-preflight.READONLY.sql`
   Continue only when `status` is `PASS`. `existing_product_identity_key`, `reports_aggregate_present`, `ambiguous_manufacturer_names`, and `brand_authenticated_write_policies` are observations. Ambiguous manufacturer names are reported and are not merged or renamed.
2. `02-migration.UNAPPLIED.sql`
   One transaction. It requires the existing empty `product_tire_specs` table and refuses if that table already contains a row or its columns, functions, triggers, or column privileges differ from the inspected production baseline. It alters that table in place. It does not replace `import_upgrade_is_member` or `can_verify_product_tire_spec`. A fingerprint mismatch aborts it. Comparisons use `md5(replace(definition, CRLF, LF))`. The error includes the raw fingerprint, the normalized fingerprint, and the expected fingerprint.
3. `03-verify.READONLY.sql`
   Continue only when `status` is `PASS`.
4. `04-rollback.UNAPPLIED.sql` only if the catalog must be removed.
   Rollback locks the catalog tables before checking that they are empty. It refuses while any specification, model, alias, audit row, or confirmation ticket exists. It drops the columns and objects added by this release and leaves `product_tire_specs` in place, including its original 17 columns. It restores the original `verify_product_tire_spec` body and the three original enabled triggers. It does not delete products, brands, sales, purchases, inventory, or report functions. It does not replace `import_upgrade_is_member` or `can_verify_product_tire_spec`.

## Consistency

Changing `products.brand_id` cannot leave a tire model from another manufacturer in place. A direct change is rejected while the specification is partial or verified. `catalog_set_product_manufacturer` is the tenant-scoped correction. Repeating the current manufacturer does nothing and creates no ticket. A real change records the previous and new manufacturer on the specification audit row, clears partial or verified state in the same transaction, and deletes its ticket before commit. A failed change rolls the ticket back with the transaction, so it cannot authorize a later update. A tire model's manufacturer cannot be changed, so existing product relationships are not dropped silently. Concurrent product and specification updates take the same product lock; the survivor is checked again and a conflicting model is rejected.

Ordinary quantity, price, stock, purchase, and sale updates do not pass through the manufacturer guard.

## Names

Alias normalization is calculated from the submitted name inside the BEFORE trigger. A normalized manufacturer alias cannot match another manufacturer's canonical name, and a new or renamed canonical name cannot match an existing alias. The same rule applies to model names and model aliases within one manufacturer, including the opposite creation order and concurrent registration. Existing ambiguous names, such as two brands that already normalize to the same text, are left in place and reported by `catalog_identity_conflicts`.

## Authorization

Shared manufacturer aliases and tire models are registered only by `service_role` or a platform administrator (`has_role_or_higher('admin')`). An ordinary business member can call the registration functions and is rejected. Tenant specification editing stays on the existing business-member and billing-write checks. Technical confirmation additionally requires `can_verify_product_tire_spec`. Performance confirmation does not. Brand table policies are not replaced. The manufacturer name guard still runs for `service_role` and for `create_brand_if_missing`, so a brand insert cannot bypass an alias collision.

## Verification and audit

`verified_at` is set with `clock_timestamp()` when an authorized user establishes partial or verified state. An ordinary update that does not change technical values or verification state keeps the original actor and timestamp. `confirm_product_tire_specification` is an explicit confirmation: it records the current acting user and a server timestamp even when the technical values are unchanged, then deletes its ticket. A client cannot store another provenance or another actor. Changing technical values on a partial or verified row requires either an explicit change to `unverified` or that confirmation. An empty row cannot be partial or verified. Partial rows may still leave unknown values NULL. Partial and verified are not vehicle fitment.

`product_tire_spec_events` is append-only for application roles, including `service_role`. UPDATE, DELETE, and TRUNCATE are rejected. A manufacturer correction stores `previous_brand_id` and `new_brand_id` on that audit row. Inherited table privileges are revoked from `PUBLIC`, `anon`, `authenticated`, and `service_role` before the intended grants. Internal trigger functions are not executable by those roles. Catalog tables also reject TRUNCATE. Confirmation tickets have no application grants.

## Performance metadata

Performance ratings are stored on `product_tire_specs`, the row for one existing product. They are not stored on the manufacturer or the tire model. EU wet grip and UTQG traction are separate columns. Unknown ratings stay NULL. Zero is not used as a placeholder.

EU label fields are `wet_grip_class` and `fuel_efficiency_class` (A–E), `external_noise_db` (50–99 dB), and `external_noise_class` (A–C). UTQG fields are `utqg_traction` (AA, A, B, C), `utqg_temperature` (A, B, C), and `utqg_treadwear` (1–1000). `eu_label_evidence` is `label` when those EU ratings were read from the label. `utqg_sidewall_evidence` is `sidewall` when those UTQG ratings were read from the sidewall. Both may be stored on the same product. Entry is manual.

Each group also has an applicability value. `unknown` means not entered. `applicable` means the ratings belong on this product and stay NULL until they are entered. `not_applicable` is an explicit classification: the rating columns stay NULL and are not treated as a class or a number. Zero and invented classes are rejected.

Performance verification is independent of technical fitment verification. `partial` confirms an incomplete review. `verified` is allowed when every applicable rating is present with its own evidence and every unavailable group is `not_applicable`. An empty review cannot be partial or verified. `confirm_product_tire_performance` records the acting user and a server timestamp. Changing a performance value, an applicability classification, or an evidence source clears that confirmation unless the same write sets it back to `unverified` or uses the confirmation function. Changing the model, size, construction, load index, speed rating, variant flags, homologation, or manufacturer clears performance confirmation and leaves the stored ratings and classifications in place. It does not clear technical confirmation unless that confirmation's own rules say so. A performance-only change does not clear technical confirmation.

`catalog_products_missing_performance` lists tire specifications that still have an applicable rating missing. A product with no tire specification is not an incomplete tire. A business user sees only the products that user can already read. Missing ratings do not block stock movements, receiving, purchases, or sales. Receiving the same product uses the specification already stored on that product. Ratings are not copied from a manufacturer or model, and missing ratings are not invented.

## Tire module boundary

No existing setting identifies a tire business. `businesses.business_type` is a sector such as retail, wholesale, or automotive. `business_categories` and `product_categories` are free-text groupings; a garage category also contains oils, parts, and brakes. This package does not add an industry table or an onboarding flow.

A product is in the tire catalog only when it has a `product_tire_specs` row. Tire completeness and tire validation follow that row. A manufacturer change on a product without that row does not write a tire audit event and does not create a specification. The shared `brands` name guard still applies to every brand write, including non-tire businesses, because manufacturer names are one shared catalog. It rejects a new colliding name. It does not rename existing brands and it does not change stock, purchases, or sales.

## Future customer club fitment

This package does not implement club offers, reservations, or a club API. When that work is approved, fitment uses the vehicle registration as the authority and evaluates the front and rear axles separately.

A personalized offer or reservation requires an exact match for width, aspect ratio, rim diameter, and construction. Load index must be greater than or equal to the required index. Speed rating must be greater than or equal to the required rating using this slowest-to-fastest order, not alphabetical order:

`A1`, `A2`, `A3`, `A4`, `A5`, `A6`, `A7`, `A8`, `B`, `C`, `D`, `E`, `F`, `G`, `J`, `K`, `L`, `M`, `N`, `P`, `Q`, `R`, `S`, `T`, `U`, `H`, `V`, `W`, `Y`, `(Y)`.

`A8` and `B` are the same 50 km/h step. `H` is 210 km/h and sits above `U` and below `V`. `(Y)` is above `Y`.

If any of those mandatory fitment values is missing, the offer or reservation is blocked. Performance ratings are comparison information only. They do not satisfy a fitment requirement, and their absence alone does not block an offer whose mandatory fitment is complete.

No performance value is inferred, read by OCR, or fetched from an external service.

## Production baseline

Production already has an empty `product_tire_specs` table. This package keeps that table and its original 17 columns. `rim_inch` stays the only rim value. `model_name`, `extra_marks`, `manufacturer_marking`, and `load_index_secondary` stay. `tire_model_id` is added as the canonical model. A free-text model name alone is not a verified model. When a canonical model is selected and the legacy name is empty, the trigger copies the canonical name into `model_name`. Structured variant fields are authoritative when set and must not contradict the retained marks. Nothing is inferred or marked verified automatically.

The inspected functions are kept by name. `can_verify_product_tire_spec` still allows only the business owner or a platform administrator, and only together with membership and the business write gate. Ordinary members are not given that permission. `import_upgrade_is_member` is not replaced.

`verify_product_tire_spec` keeps its signature, owner, security definer mode, search path, and execute grant. Its body now repeats the production authentication, lock order, and expected-snapshot comparison, then opens the same single-use reverify ticket used by `confirm_product_tire_specification` and sets `verification_state` to `verified`. The specification trigger writes `verified_at`, `verified_by`, and `verification_provenance`, and it deletes the ticket. The legacy call cannot write those attribution columns itself, and a stale manufacturer, specification, or `updated_at` is rejected. There is no second verification path with a weaker rule.

The three existing product and specification triggers are removed inside the migration transaction. Their business-reassignment refusal and manufacturer-invalidation behavior move into `products_s42b2_brand_guard`, which runs before every product update and returns without a specification write when the manufacturer is unchanged. `product_tire_specs_before_write` is the only specification before-trigger. A manufacturer change clears both technical and performance verification once. A SKU-only edit keeps verification. A product with no specification is not validated as a tire.

Authenticated keeps column INSERT and UPDATE on the legacy data columns and receives the same column grants for the new data columns plus `verification_state` and `performance_verification_state`. `verified_at`, `verified_by`, provenance, and the performance attribution columns are not granted. `service_role` receives SELECT on the specification and not INSERT, UPDATE, or DELETE. The existing specification policies stay. A second permissive policy is not added. Internal trigger functions stay revoked from application roles. `product_tire_specs_on_product_change` remains executable only by its owner so rollback can attach it again.

Preflight and the migration both compare the normalized function bodies, owners, security mode, search path, execute privileges, enabled trigger definitions, forced row security, and the protected verification columns. Either one aborts when the baseline differs. The migration repeats that comparison after taking share locks and after confirming the table is empty.

## Production inspection

If this schema has not been confirmed on production, run only `01-preflight.READONLY.sql`. It is read-only. Do not continue when it returns `FAIL`.
