# P0 hotfix — business conflicts return PT409

Unapplied. This package is outside `supabase/migrations`. Do not execute it on production until it has been independently reviewed. Do not install S4.2B.4 with it. Do not restart Supabase, terminate connections, or upgrade compute as part of preparing this package.

The incident is a manually raised business conflict using SQLSTATE `40001`. PostgREST builds before 16.0 retry that SQLSTATE with no counter. The stored row does not change, so every retry fails the same way. This package changes only that business SQLSTATE to `PT409` in four installed functions. A genuine PostgreSQL serialization failure is unchanged, because these functions no longer raise `40001` and they do not catch an engine serialization failure.

PostgREST version: **unknown**. It is not stored in a catalog this package can read. `01` and `05` print `application_name`. If that value is only `postgrest`, the version stays unknown.

## Files

| File | Role |
| --- | --- |
| `01-preflight.READONLY.sql` | Read the live definitions, grants, backends, transaction-id age, and statement statistics. Passes only when the four functions still match the deployed baseline. |
| `02-hotfix.UNAPPLIED.sql` | Replace the business `40001` with `PT409`. Refuses any other body. |
| `03-verify.READONLY.sql` | Confirm the new fingerprints, messages, security definer, `search_path`, and authenticated-only execute. |
| `04-rollback.UNAPPLIED.sql` | Restores the original `40001` bodies. See the warning below. |
| `05-looping-backends.READONLY.sql` | Snapshot of authenticator PostgREST backends still running one of the four RPCs. |
| `06-targeted-termination.UNAPPLIED.sql` | Shipped with approval withheld. Terminates only a rechecked pid. |
| `07-test-results.md` | Isolated results. No production execution. |

## Deployed baseline

`01` and `02` refuse to continue unless `md5(replace(pg_get_functiondef(...), E'\r\n', E'\n'))` is exactly:

| Function | Exact fingerprint |
| --- | --- |
| `confirm_product_tire_specification_at` | `d51f18a4236c5c6bd44ca74a041e733a` |
| `confirm_product_tire_performance_at` | `b33e23a4ce25ec82a89fa3fe080751cf` |
| `catalog_set_product_manufacturer_at` | `5a30694a735e74c0737c415c0e7fac6b` |
| `verify_product_tire_spec` | `d9881b1a85daba2afae8b4c638e8ab92` |

If any live fingerprint differs, stop. Do not reconstruct a body. The isolated suite reproduced these four hashes from the installed S4.2B.2 and S4.2B.3.2 sources before applying `02`.

## What stays the same

Messages, signatures, return types, authorization, tenant checks, `SECURITY DEFINER`, `search_path`, advisory locks, row locks, optimistic comparisons, and the inner functions. Grants are reaffirmed: `REVOKE` from `PUBLIC`, `anon`, and `service_role`; `GRANT EXECUTE` to `authenticated` only. The unapplied FIFO package is not part of this change. Its `40001` is untouched.

## Installation sequence

Prefer installing the corrected functions before terminating backends. Each PostgREST retry is a new transaction, so the next attempt uses the replaced body and returns once.

1. Run `01-preflight.READONLY.sql`. It must end with `PREFLIGHT PASS`. Record `age(datfrozenxid)`, the API-context / `set_config` counter, query id `6694817731656792701`, CPU, memory, and connection counts. An absent or low `calls` value is not proof the loop is absent: a statement that raises may never increment `pg_stat_statements.calls`.
2. While `01` still matches, run `02-hotfix.UNAPPLIED.sql`.
3. Run `03-verify.READONLY.sql`. It must end with `VERIFY PASS`.
4. Run `05-looping-backends.READONLY.sql` more than once. A backend between attempts can be missing from a single sample.
5. Deploy the editor change when the client release is ready. The server loop does not depend on that deploy. After `PT409`, the editor treats the conflict as final, keeps the draft, and does not send the same mutation again until the product changes.

If `02` waits on a lock held by a looping backend, stop and use the narrow exception:

1. Tell operators not to save a manufacturer correction, technical confirmation, performance confirmation, or legacy verification until `03` passes. A new request during that gap can start another `40001` loop.
2. Run `05` again and copy only those rows into `06`.
3. In `06`, set `v_approval` to `approved` and insert the copied pid, `backend_start`, and `application_name`. The script refuses an empty list, a pid whose start time or application name differs, a name other than `postgrest`, a user other than `authenticator`, or a query that is not one of the four RPCs. It does not terminate every authenticator connection.
4. Run the edited `06` only for those rows. Then run `02` immediately and continue at step 3 above.
5. Run `05` again. Do not restart the project.

## Rollback warning

`04-rollback.UNAPPLIED.sql` puts the business `40001` back. On PostgREST before 16.0 that restores the unbounded retry. Prefer a forward fix after deployment. Do not use `04` as a routine rollback.

## S4.2B.4 reconciliation

The reviewed S4.2B.4 package was not modified and is not installed here.

`docs/v2/s42b4/02-preflight.READONLY.sql` (fingerprint list, the two confirm functions) and `docs/v2/s42b4/04-post-install.READONLY.sql` (the same list) print a live whitespace-collapsed fingerprint:

`md5(regexp_replace(pg_get_functiondef(...), '[[:space:]]+', ' ', 'g'))`

They do not embed the old exact hashes. `06-production-dependencies.READONLY.sql` checks that the signatures exist. `03-rollback.UNAPPLIED.sql` does not replace these four functions. `scripts/s42b4-catalog-search.mjs` compares stub bodies, so the reviewed isolated suite does not see this hotfix.

After this hotfix the preserved values for a later B.4 install are the post-hotfix bodies. `03` requires both algorithms:

| Function | New exact fingerprint | New B.4 whitespace fingerprint |
| --- | --- | --- |
| `confirm_product_tire_specification_at` | `00142cd6a99b837ae859be72b6a02c97` | `92e3587a5bb25c2d1f918cd8cc4e3b8e` |
| `confirm_product_tire_performance_at` | `9aa915a32129573118b807f4ded8f18b` | `47374a13083643f41b1950f4fd81d5e2` |
| `catalog_set_product_manufacturer_at` | `e32230bb572a56d2af3897e4933fc53c` | `8a9b6fb962941d2978712bef6c9a8ca0` |
| `verify_product_tire_spec` | `88af21a9810eaff490ccd1c5fe4e925d` | `0c05190934072cb24425ad35c30985a5` |

`catalog_set_product_manufacturer_at` and `verify_product_tire_spec` are not in the B.4 list of 15 fingerprints. The two confirm functions are. When B.4 is later installed, its preflight and post-install lines for those two functions must equal each other and must equal the whitespace fingerprints above. Do not expect `d51f18a4` or `b33e23a4`.

Do not re-run these as acceptance of this hotfix. They still require the pre-hotfix exact hashes:

- `docs/v2/s42b3/03-verify.READONLY.sql` (all four)
- `docs/v2/s42b3/02-migration.UNAPPLIED.sql` (legacy verification hash, already used as an install guard)
- `docs/v2/s42b33/01-preflight.READONLY.sql`, `02-migration.UNAPPLIED.sql`, and `03-verify.READONLY.sql` (the three `_at` wrappers)

Those packages stay as reviewed. A later package that hardcodes the old hashes has to be reconciled to the table above before it is applied. That edit is not part of this hotfix.

## Production acceptance

Do not call a failing RPC on purpose.

After `03` reports `VERIFY PASS`:

- The four definitions, owners, security definer, `search_path`, and grants match `03`.
- `05`, sampled more than once, shows no authenticator `postgrest` backend whose query is one of the four RPCs.
- The `set_config` / API-context counter's rate is lower than the rate recorded from `01`. Compare calls over a measured interval.
- CPU, memory, and connection counts are back to ordinary traffic.
- `age(datfrozenxid)` is no longer climbing at the incident rate. Record it beside the `01` reading.
- New manufacturer-conflict errors are not recurring in the database log. Existing historical `40001` lines can remain.
- An ordinary product edit that does not conflict saves and returns.

Query id `6694817731656792701` may stay low. That is not the acceptance signal.

## Client

`PT409` and a leftover `40001` both map to `המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.` The editor keeps the unsaved draft, blocks another save of that same product, and Save and Next does not advance. A timeout or a dropped response still uses the existing uncertain hold. The Hebrew conflict is not treated as uncertain and is not sent again automatically.
