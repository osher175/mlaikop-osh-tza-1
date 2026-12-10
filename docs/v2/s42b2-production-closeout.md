# S4.2B.2 canonical tire catalog production closeout

Status: manually applied and verified in production on 10 December 2026.

S4.2B.2 is closed. Do not begin S4.2B.3 from this record. The package README still describes the installation order and says the package is unapplied. That sentence is historical. This closeout supersedes it.

The installed SQL stays in `docs/v2/s42b2`. It is not copied into `supabase/migrations`. The Supabase migration runner does not apply `docs/v2`, so this install is recorded here and is not replayed by a later deploy. The `.UNAPPLIED.sql` names are historical. The file bytes stay frozen so the applied hashes and the isolated harness keep reading the same package.

## Do not replay

- Do not run `docs/v2/s42b2/02-migration.UNAPPLIED.sql` again.
- Do not run `docs/v2/s42b2/04-rollback.UNAPPLIED.sql`.
- Do not copy `docs/v2/s42b2` into `supabase/migrations`.
- A second run of the forward file aborts. The catalog tables already exist, and the pre-install function fingerprints no longer match. That guard is not a reason to run it again.

The production execution copy was `C:\Users\oshri\Desktop\Mlaiko-S4.2B.2-Review`. These are the LF SHA-256 values of that copy and of the repository files:

| File | SHA-256 |
| --- | --- |
| 01-preflight.READONLY.sql | `0DAB3502BB541915F799F5D059A04D810D5531D249726A406F760B183B17C308` |
| 02-migration.UNAPPLIED.sql | `48702E5A0CDB9A9C695807DF9D464546C1FC33A8501BF5C01B238360A86F71AE` |
| 03-verify.READONLY.sql | `244B3E7F16AA4A8671224FBE1F83D70EFF37F5171A0F7C77D02A596E528FA60C` |
| 04-rollback.UNAPPLIED.sql | `D19235C3FC8013F0C9088094D5C90DFA89BCD9CF38944377C962F1B306DD07A6` |
| README.md | `9F5324D64A06A395D5C223D1D86F5A996783DAEDA5561A22C7D6C569B2FD9ACF` |

Rollback was not executed.

## In-place upgrade

`public.product_tire_specs` already existed and was empty. The migration altered that table. It did not drop or recreate it. All 17 original columns remain, in their original order:

`product_id`, `business_id`, `model_name`, `width_mm`, `aspect_ratio`, `rim_inch`, `load_index`, `speed_rating`, `extra_marks`, `manufacturer_marking`, `internal_sku`, `manufacturer_sku`, `created_at`, `load_index_secondary`, `updated_at`, `verified_at`, `verified_by`.

`rim_inch` remains the only rim value. `tire_model_id` is the added canonical model. `model_name` remains for existing import readers. Products already had `UNIQUE (business_id, id)`, so this install did not add a second product identity key. No product, brand, sale, purchase, inventory row, or financial report function was replaced.

## Legacy verification

`verify_product_tire_spec` keeps its original signature, owner, security-definer mode, search path, and authenticated execute grant. It still requires an authenticated user, business membership, business write permission, and owner-or-administrator verification permission, including the same checks after the product lock. It still locks the product before the specification and still rejects a stale manufacturer, specification, or `updated_at`.

The installed body does not write `verified_at` or `verified_by` itself. It opens the same single-use reverify ticket as `confirm_product_tire_specification` and sets `verification_state` to `verified`. The specification trigger writes the actor, timestamp, and provenance, then deletes the ticket. There is no second verification path with a weaker rule.

## Authorization

Technical confirmation requires `can_verify_product_tire_spec`: the acting user must be the business owner or a platform administrator, together with membership and the business write gate. An ordinary business member cannot confirm a technical specification. Performance confirmation stays on membership and the business write gate. `import_upgrade_is_member` and `can_verify_product_tire_spec` were not replaced.

Authenticated insert and update remain column grants. The new data columns and the two verification-state columns are included. `verified_at`, `verified_by`, provenance, and the performance attribution columns are not granted. `service_role` can select specifications and cannot insert, update, or delete them. The existing specification policies remain the only policies.

## Independent verification

Technical verification and performance verification are separate. A performance change does not clear technical verification. A technical or manufacturer change clears performance verification and leaves the stored ratings in place. EU label evidence and UTQG sidewall evidence are separate and may both be stored. Unknown stays null. Not-applicable stores no rating and is not zero. A product without a specification is not treated as an incomplete tire.

The passing production verification compared these 25 LF-normalized function fingerprints:

| Function | MD5 |
| --- | --- |
| `brand_alias_before_write()` | `459f18a8bb9b89235853dad8bf3cca33` |
| `brands_s42b2_name_guard()` | `a63f49662fd1f616c5947a94ff568a6c` |
| `catalog_actor_can_write(uuid)` | `3a45f601fc7fab169e771924a9254e3c` |
| `catalog_format_load_speed(integer,text)` | `4d0cdc2db02e8b974f378014c55542f2` |
| `catalog_format_manufacturer_model(text,text)` | `8ba6c9a230e3419939a715bb7b904767` |
| `catalog_identity_conflicts()` | `4670d8d0af64e8a26b8486730ca11058` |
| `catalog_lock_product(uuid)` | `40d6f6e5d5b22dd06008af06482e9c7a` |
| `catalog_name_lock(text,text)` | `28c0a9485bbf2aa29b09ee22a9d88f8e` |
| `catalog_normalize_name(text)` | `29b2071d91ac5f4387db923019474f36` |
| `catalog_refuse_truncate()` | `4c52a86bff48a515f6bef64e75989733` |
| `catalog_set_product_manufacturer(uuid,uuid,uuid)` | `5f31cbccc674e9ebdf7c4e34f450717e` |
| `catalog_shared_can_write()` | `0b5aa6ccb9dd3be7645bb48a8723e89b` |
| `confirm_product_tire_performance(...)` | `1997f8e0c5f7701d065b7ad4cb33f575` |
| `confirm_product_tire_specification(...)` | `c92bb3ac664df893034aff30be05ea4d` |
| `product_tire_spec_audit()` | `f1b3d11bb9fd9767722d2eb908ffd172` |
| `product_tire_spec_events_freeze()` | `2d8fbd93ffd13635ff2155851daf0a7d` |
| `product_tire_specs_before_write()` | `a55457d64fd070d3a9a632409d4dc538` |
| `products_s42b2_brand_guard()` | `e3f80b55c7b411aac6ab858ca0f78015` |
| `register_brand_alias(uuid,uuid,text)` | `a51cf81e5496a5948c3aa12a03efe401` |
| `register_tire_model(uuid,uuid,text)` | `dbbc2eea403ac16192746658feabe2b6` |
| `register_tire_model_alias(uuid,uuid,text)` | `5748cd343cc0881ce8ab88ca0aa81132` |
| `resolve_manufacturer(text)` | `0be7988cf4d33839e6e87f967c6b2484` |
| `tire_model_alias_before_write()` | `5f1206f8a5b71a875ff941322ca42c47` |
| `tire_models_s42b2_brand_guard()` | `649296c15fa3d9ca431db9240416abfa` |
| `tire_models_s42b2_name_guard()` | `9eb8a19caf05612cb4d7c772efce370a` |

## Rollback eligibility

`04-rollback.UNAPPLIED.sql` was not run. It locks the catalog tables, then refuses while any of these exist:

- a `product_tire_specs` row
- a `product_tire_spec_events` row
- a `tire_models` row
- a `tire_model_aliases` row
- a `brand_aliases` row
- a `s42b2_catalog_tickets` row

While those catalogs are empty it would remove only the objects this release added, restore the original `verify_product_tire_spec` body and the three original triggers, and leave the original 17 specification columns in place. It does not delete products, brands, sales, purchases, inventory, or report functions. The first specification, model, alias, audit event, or confirmation ticket closes that window. After that, recovery is a database backup restore, not this file.

The operator confirmed that a backup exists. Restore capability and the exact backup timestamp were not independently verified.

## Production evidence

Confirmed by the operator on 10 December 2026. This closeout does not repeat a production query.

- Preflight: PASS. Failures: none.
- Existing product identity key: `UNIQUE (business_id, id)`.
- Financial reporting aggregate present: true.
- Ambiguous manufacturer names: none.
- Migration: success. No rows returned.
- Post-installation verification: PASS. Failures: none.
- Verification inspection: `s42b2-canonical-tire-catalog-verify`.
- Catalog function fingerprints returned: 25.

Isolated PostgreSQL 15 acceptance before this install was 55/55 PASS, including the legacy RPC, authorization, invalidation, and empty-rollback restoration checks. `npx tsc -p tsconfig.app.json --noEmit` and `npm run build` both exited 0. Those checks were not rerun against production.
