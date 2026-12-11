# S4.2B.3.2 release package

This package is not applied to production. It adds three guarded entry points and removes authenticated execute from the installed confirmation functions. It does not replace those functions and it does not change catalog rows.

## Confirmation concurrency

`confirm_product_tire_specification` and `confirm_product_tire_performance` lock a product and write the caller's values. They do not compare those values with the row the caller loaded. A stale call can overwrite a newer specification and mark the stale values verified.

Each `*_at` wrapper checks the acting user, business membership, and the operation's existing authorization before it takes the product advisory lock or reads a product or specification. Technical confirmation still requires `catalog_actor_can_write` and `can_verify_product_tire_spec`. Performance confirmation and manufacturer correction still require `catalog_actor_can_write` only. An unauthorized caller receives `Not authorized for this business` (`42501`) for a missing row, a stale row, and another business's row.

The wrapper then takes `catalog_lock_product` and locks the business-scoped row. It calls the installed function only when the locked row still matches the loaded version. Authenticated clients call the wrappers and do not fall back. `service_role` is not granted execute on the wrappers. It keeps its existing execute grant on the installed functions.

`verify_product_tire_spec` already compares the loaded specification and brand, including `updated_at`. An outsider receives the same `access denied` for a missing product and for another business's product. The editor does not call it. Its body and authenticated execute grant are unchanged.

## Editor save

A failed specification save keeps the caller's draft and the concurrency token that draft was based on. A newer row is not adopted as the token for the next attempt. After a confirmation write that remains current, only that write's token is kept so a retry does not overwrite a later change. Save-and-next advances only when the save returns success. Stock retries keep the same operation key. Unknown tri-state values are stored as NULL.

## Registering a missing tire model

`register_tire_model` requires `catalog_shared_can_write`, which is not granted to an ordinary business user. A platform administrator registers the canonical model. This editor does not create a manufacturer, a model, or an alias, and it does not add an approval queue.

## Speed ratings A1–A8 and (Y)

The catalog check allows those symbols, and the retained earlier check allows only one or two letters. Their intersection does not include A1–A8 or `(Y)`. The editor does not offer them and does not substitute another letter. Customer fitment must not treat those symbols as supported until that retained check is corrected.

## Production order

1. Run `01-preflight.READONLY.sql` as the function owner. Continue only when the status is PASS.
2. Apply `02-migration.UNAPPLIED.sql`. It is one transaction. A failed precondition leaves the database unchanged.
3. Run `03-verify.READONLY.sql`. Continue only when the status is PASS.
4. Release the application build that calls the `_at` functions.
5. If verification fails, apply `04-rollback.UNAPPLIED.sql`. It is one transaction and restores authenticated execute on the installed functions without granting anything else.

## Manual check after deployment

- Save a technical value, close the editor, and reopen the same product.
- Confirm technical data as a user who may verify specifications.
- Confirm performance data as a user who may write catalog data.
- Confirm that a user without technical verification permission cannot confirm technical data.
- Change the specification in a second session, then confirm from the first. The newer row must remain unverified by the stale call.
- Fail a save and confirm the editor stays on the same product with the draft still visible.
- Open an ordinary product that has no tire specification and confirm the tire tabs stay hidden until specification entry is started.

## SHA256

```
1edb9b127a4f5762a828858cd2356af2d80ecfce7a647554cfd0875c1b1cd27d  01-preflight.READONLY.sql
79bac85deba1a13b44341f346aa0bb07c5e2779037b0ffb5d7ebb4dbfda55f01  02-migration.UNAPPLIED.sql
72eff659a207b22170fd94920de2b86954c90b7498ecfd304ff200b1b56bfeac  03-verify.READONLY.sql
03f739473e66626faac1f4336ba6e4dfc23d25bdd74d6d40a364614152bdbd43  04-rollback.UNAPPLIED.sql
```

The README hash is recorded beside these four in `SHA256SUMS.txt` after this file is final.
