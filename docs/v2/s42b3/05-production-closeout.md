# S4.2B.3 production closeout

Status: the S4.2B.3.2 SQL package was manually applied in Mlaiko production and verified there. Do not run it again.

The five release files below are the installed package. Their bytes stay as verified. This closeout is a separate record and is not part of that hash set.

## Do not replay

`02-migration.UNAPPLIED.sql` is kept under its original name so the verified hash still identifies the installed text. It has already been applied. Running it again hits its transaction precondition that the timestamp guards must be absent, raises, and rolls the transaction back. Do not treat that file as a pending migration, and do not copy it into `supabase/migrations`.

`04-rollback.UNAPPLIED.sql` remains the recovery package. Do not execute it unless a later incident requires the installed guards to be removed. Rollback is one transaction and restores authenticated execute on the original confirmation functions only.

## Installed package

| File | SHA256 |
| --- | --- |
| `01-preflight.READONLY.sql` | `1edb9b127a4f5762a828858cd2356af2d80ecfce7a647554cfd0875c1b1cd27d` |
| `02-migration.UNAPPLIED.sql` | `79bac85deba1a13b44341f346aa0bb07c5e2779037b0ffb5d7ebb4dbfda55f01` |
| `03-verify.READONLY.sql` | `72eff659a207b22170fd94920de2b86954c90b7498ecfd304ff200b1b56bfeac` |
| `04-rollback.UNAPPLIED.sql` | `03f739473e66626faac1f4336ba6e4dfc23d25bdd74d6d40a364614152bdbd43` |
| `README.md` | `c294db95d9cd54655f374f9041b8ed4abdb97df9e826eac4dda4991cbc3eec08` |

The operator confirmed that all five hashes matched the files that were installed.

## Production results

Reported by the operator after installation. This closeout does not repeat those queries.

- S4.2B.2 baseline was already installed and verified.
- Production preflight: PASS. Failures: `[]`.
- Backup existence and installation were explicitly approved by the operator.
- Migration execution: Success. No rows returned.
- Production verification: PASS. Failures: `[]`.

The database is ready for the application that calls the `_at` functions.

## Authorization

Authenticated execute was removed from:

- `confirm_product_tire_specification`
- `confirm_product_tire_performance`
- `catalog_set_product_manufacturer`

Authenticated execute was granted only on:

- `confirm_product_tire_specification_at`
- `confirm_product_tire_performance_at`
- `catalog_set_product_manufacturer_at`

`anon` cannot execute the wrappers. `service_role` was not granted the wrappers. Its existing execute grant on the three original functions was left unchanged.

Each wrapper checks the acting user, business membership, and the operation's existing rule before it locks or reads a product or specification. Technical confirmation still requires catalog write and `can_verify_product_tire_spec`. Performance confirmation and manufacturer correction still require catalog write only. An unauthorized caller receives one denial, `Not authorized for this business` (`42501`), for a missing row, a stale row, and another business's row.

`verify_product_tire_spec` was not replaced. It already compares the loaded specification, including `updated_at`, and returns the same access denial for a missing product and another business's product. The application does not call it.

## Concurrency

The original confirmation functions write the caller's values after locking the product. They do not compare `updated_at`. The wrappers take `catalog_lock_product`, lock the business-scoped row, and call the original function in the same transaction only when that row still matches the loaded version. A stale technical confirmation, a stale performance confirmation, a stale manufacturer correction, and a confirmation racing an in-flight specification change are rejected.

The application calls only the `_at` functions. If PostgREST reports that a wrapper is missing, the client shows a failure and does not call the original function.

## Application

The existing product editor is the release surface. It keeps the three tabs, the compact tablet layout, searchable manufacturer and model selectors, separate completeness and verification, and ordinary editing for a product with no tire specification. Tire tabs appear only after an existing specification is loaded or the operator starts specification entry. Opening the editor does not insert a specification row.

Partial saves name what was stored and what failed. Save-and-next advances only after every required write returns success. The review route `/dev/s42b3` is compiled only when `import.meta.env.DEV` is true.

## Remaining limitations

- Authenticated browser persistence has not been tested. The operator decided not to establish a separate application testing environment. Manual acceptance follows publication.
- Backup restoration capability has not been independently tested.
- Product details, stock, manufacturer correction, and the specification remain separate writes. A partial failure is reported and is not compensated automatically.
- `service_role` can still execute the original confirmation functions.
- A1–A8 and `(Y)` are unsupported. They are not mapped to other letters. Customer fitment waits until the retained speed check is corrected.
- Registering a missing canonical model remains a platform-administrator action through `register_tire_model`. There is no approval queue.
