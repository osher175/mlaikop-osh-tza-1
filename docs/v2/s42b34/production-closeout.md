# S4.2B.3.4 production closeout

Status: frontend hotfix only. No database migration. No production SQL was run while preparing or recording this closeout. The installed S4.2B.3.3 package stays as it is. Do not begin S4.2B.4 from this record.

Baseline before this hotfix: `552ab21221776674f385bf6ddfb064bb9d571bd2`.

The production evidence was barcode `4019238055887`, Continental, Eco Contact 6, `195/65R15 91V`. The editor dialog stays mounted while the inventory list changes the product it shows.

## Frontend root causes

Two separate client paths produced the two production failures.

The prolonged save treated an unchanged manufacturer as a correction. `expectedBrandRef` was refreshed only when `product.id` changed. Reopening the same product reloaded `brand_id` into the form and left the previous token in place. Save then called `catalog_set_product_manufacturer_at` because the form and the token disagreed. The product-row update had already committed, so the failure toast named the product details as saved and the manufacturer correction as unfinished. The two to three minutes were the wait for that RPC. The database no-ops an equal brand only after it has taken its locks.

The verification failure was not a performance rule. A complete technical specification with zero performance ratings was blocked in the client before any confirmation RPC. The physical-inspection checkbox only enabled separate technical buttons, and Save did not call confirmation. While the model list for the selected manufacturer was still loading, a selected model with no loaded brand was classified as a cross-manufacturer conflict. That conflict blocked full verification and stopped the specification write. Filling the performance ratings took long enough for the model list to arrive, so the later save no longer saw that conflict. `confirm_product_tire_specification` does not read performance columns. Unknown performance applicability is not a failed technical verification.

A model brand that has not loaded is no longer a cross-manufacturer conflict. A known model brand that differs from the product brand still is. The database trigger remains the authority for a real manufacturer mismatch.

## Prolonged server response

The original SQLSTATE was not captured. Production was not queried, and this closeout does not query it.

A detected deadlock (`40P01`) fails in about a second. The observed two to three minutes fits a lock wait or a dropped HTTP request lasting until a gateway or statement timeout. `catalog_set_product_manufacturer_at` takes the catalog advisory lock and then the product row. A direct brand-changing `products` update takes the product row and then the advisory lock. Those orders can wait on each other. The equal-brand path inside the RPC still takes the locks before it returns. The client no longer calls that RPC when the persisted brand already matches, so this reopen path does not enter that wait. The original in-server wait itself was not reproduced.

## Dirty-field save planning

Save writes a stage only when that stage changed.

- Stock still goes through the inventory movement, with the existing operation key. Quantity is not written by the product update.
- The product row is updated only when a metadata field changed. An explicit blank cost keeps the stored cost. An explicit `0` is a known cost. Price `0` is stored as null, matching the previous write.
- A missing low-stock threshold row is left missing. The displayed default of 5 is not inserted unless the operator changes the number.
- The specification is written only when a specification field changed.
- A manufacturer correction RPC runs only when a specification exists and the selected brand differs from the persisted brand.

A save with no edits and no verification request performs no catalog write and reports "אין שינויים לשמירה".

## Manufacturer no-op

Reopening the same product refreshes the expected brand from `product.brand_id`. Comparison is case-insensitive. Empty and `none` are null. If the form and the token disagree and a specification exists, the current `brand_id` is read first. When that stored brand already matches the form, the correction RPC is not called. A real change still calls `catalog_set_product_manufacturer_at` with the current expected brand. The optimistic check inside that RPC is unchanged.

## Physical inspection confirmation

"שמור שינויים" and "שמור ועבור לבא" share one plan. The checkbox "בדקתי את המפרט מול הצמיג בפועל" is the technical verification request for the current draft. The separate technical verification buttons are removed. Performance verification buttons stay.

- Checkbox clear: changed data is saved, and existing verification is left as it is.
- Checkbox set and the six technical fields complete: one call to `confirm_product_tire_specification_at` for full verification.
- Checkbox set and one to five technical fields filled: one call for partial verification.
- Checkbox set and no technical field filled, or a blocking conflict: verification is refused. If other fields were saved, the toast is "הנתונים נשמרו, אך האימות לא הושלם", the draft stays, and Save and Next does not advance.

The confirmation RPC writes the technical columns it owns once. Model name, secondary load, marks, manufacturer marking, and SKU are written first when those columns changed, because the specification trigger treats the first four as technical identity. A new specification is inserted as those outside columns, or as an empty shell, and the RPC then writes the technical fields. An explicit re-check of an unchanged complete specification sends one confirmation with the current `updated_at` and no preceding technical update.

A user who cannot verify does not see the checkbox. The note that verification permission is absent remains. `can_verify_product_tire_spec` is unchanged: owner or platform administrator only.

The checkbox is cleared when a product opens, when the product changes, and when a technical identity field changes after it was checked. A SKU-only edit or a performance-only edit keeps it. It is cleared after the server returns the requested state with `verified_at` and `verified_by`. A failed or uncertain verification keeps the draft and the checkbox.

Outcome titles, used only after the persisted result is known:

- "השינויים נשמרו בהצלחה"
- "המפרט הטכני נשמר ואומת בהצלחה"
- "המפרט הטכני נשמר ואומת חלקית"
- "הנתונים נשמרו, אך האימות לא הושלם"
- "לא ניתן לאשר את תוצאת השמירה כרגע"

## Independent verification

Technical confirmation does not read or write performance ratings, and it does not mark unknown applicability as not applicable. Missing or partial performance ratings do not block technical verification. Performance confirmation stays on `confirm_product_tire_performance_at`. Staff may still confirm performance. Technical verification stays owner or platform-administrator only.

A technical identity change without a new verification request still invalidates existing technical verification through the existing specification write. A SKU-only or price-only save does not.

## Client timeout

Each save stage waits at most 8 seconds (`SAVE_STAGE_BUDGET_MS`). The database `statement_timeout` was not changed. Aborting the browser request does not cancel a Postgres transaction that has already started. The stages are stock, product, threshold, manufacturer, specification, and technical confirmation.

On an unchanged Continental save the six stages are skipped at 0 ms. A full technical confirmation schedules the confirmation stage and skips the separate specification write, because the confirmation RPC owns that write. A measured manufacturer stage in the unit timer was 12 ms. That measurement is the local timer, not a production RPC.

## Uncertain-write hold

A client timeout or a dropped response is uncertain for 180 seconds (`UNCERTAIN_OVERLAP_MS`). The spinner still ends at 8 seconds. The hold is a refusal to send a second correction, not a longer spinner and not a cancellation.

- One read follows the timeout.
- If the requested value is already visible, it is adopted and no second RPC is sent. For confirmation, adoption also requires a new `updated_at`, `verified_at`, and `verified_by`.
- If the read still shows the previous value, or the read fails, the next click during the 180 seconds does not send another product update, manufacturer correction, specification write, or confirmation. The toast is "לא ניתן לאשר את תוצאת השמירה כרגע".
- After 180 seconds, one user click may try again. That retry is not automatic.
- A definite SQL error is not held: `40001`, `57014`, `40P01`, `55P03`, `23514`, and `42501`. Those statements have ended. The specific Hebrew error is shown, and a later click may retry.
- The stock operation key is kept. A held save does not post a second stock movement.
- The hold belongs to the product id. Opening a different product clears it. Reopening the same product keeps it, so a quick reopen does not overlap a transaction that may still be running.
- Save and Next advances only when every requested stage, including verification, has succeeded.

Limitation: after 180 seconds a user attempt is allowed even if an unusually long transaction were still running. The guarded RPCs still reject a stale `updated_at` or a stale expected brand. A browser abort still cannot cancel Postgres.

## Concurrency and idempotency

The hotfix uses the installed functions. It does not replace them with a direct write of `verification_state`.

- `catalog_set_product_manufacturer_at` keeps authorization, the advisory lock, the expected brand, and the correction ticket.
- `confirm_product_tire_specification_at` and `confirm_product_tire_performance_at` keep authorization, the expected `updated_at`, attribution, and the reverify ticket.
- Identity changes still invalidate verification through the existing specification trigger.
- Product and business predicates stay on the writes.
- Stock movements keep their operation key. A repeated sale, purchase, or adjustment signature reuses that key.

## Customer-club eligibility

`isCustomerClubFitmentEligible` was added during the hotfix and returned false for every verification state. The editor did not call it. It has been removed, and the tests that locked that result have been removed. No replacement helper was added.

`verification_state = verified` remains a full technical confirmation. `partial` remains a different state and is not full verification. Unverified remains unverified. That distinction is the technical prerequisite only. It is not a vehicle-fitment decision.

The club API was not changed. It still returns `tire_spec: null` and `tire_spec_verified: false` for every product. Club fitment is not active.

Future customer-club eligibility is S4.2B.5. It will additionally require an exact width, an exact aspect ratio, an exact rim diameter, a compatible construction, a sufficient load index, a sufficient speed rating compared by speed capability, and the remaining approved vehicle-specific requirements. Missing performance ratings do not disqualify an otherwise technically verified specification.

## Local test results

Run after the eligibility helper was removed. No production database was used.

- `node --experimental-strip-types src/lib/catalog/tireCatalog.test.ts`: PASS. Unchanged Continental stages `stock product threshold manufacturer spec technical_confirmation` were skipped at 0 ms. Budget 8000 ms. Overlap hold 180000 ms. Measured manufacturer timer 12 ms. A full confirmation schedules `technical_confirmation` and skips `spec`. Follow-up of a previous value inside the window is `hold`, a visible requested value is `adopt`, and a previous value at 180000 ms is `proceed`.
- `node scripts/run-s42b2-catalog.mjs`: `ISOLATED_DB_PASS`, 55 checks. Included `same_manufacturer_correction_is_noop`, `performance_partial_independent`, `sku_edit_preserves_verification`, `stale_snapshot_rejected`, and `ordinary_member_cannot_verify`.
- `node scripts/s42b3-concurrency.mjs`: `S42B3_CONCURRENCY_PASS`. Stale technical confirmation, stale performance confirmation, and stale manufacturer correction were rejected. Current technical confirmation and staff performance confirmation were accepted. The two database suites were not run at the same time.
- `npx tsc -p tsconfig.app.json --noEmit`: exit 0.
- `npx vite build`: exit 0 in 28.2 s. Bundle `dist/assets/index-CfOLXJT8.js`.

## Remaining live acceptance

The published editor was not clicked. These checks are still open on a live business, without creating test records beyond ordinary operator use:

- Reopen the same Continental product, leave the manufacturer unchanged, and save. No manufacturer-correction failure, and the save does not sit on "שומר..." for minutes.
- Complete technical specification, zero performance ratings, checkbox set: full technical verification, performance stays unverified, unknown applicability stays unknown.
- Complete technical specification with only some performance ratings: full technical verification, performance is not confirmed automatically.
- Save with the checkbox clear: changed fields persist, and an existing verification remains.
- Partial technical specification with the checkbox set: partial verification only, and the product is not treated as fully verified.
- A user without verification permission does not see an actionable checkbox, and no confirmation RPC runs.
- Save and Next advances only after the requested verification succeeds. A failed or uncertain verification stays on the product and keeps the draft.
- The checkbox resets when opening another product and after a technical identity edit. It stays set for a SKU-only or performance-only edit.
- A second save with no edits performs no catalog write.
- An explicit re-check of an unchanged complete specification records a new verifier and timestamp through the confirmation RPC.
- Performance verification from its own buttons still works on its own.
