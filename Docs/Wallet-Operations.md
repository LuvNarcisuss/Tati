# Diamond wallet operations

My Wallet and the AI trip planner use the signed-in traveler’s entries in `public.wallet_entries`. The catalog determines how many Diamonds each verified purchase credits. The store environment is part of the purchase record. A retry must resolve to the original credit. The planner checks available Diamonds after subtracting active reservations and posts one debit when it saves a complete result.

## Purchase verification

| Store | Evidence for a new credit | Account eligibility |
| --- | --- | --- |
| Xcode StoreKit Test | The Debug simulator app checks a StoreKit-verified unfinished consumable, its bundle, product, quantity, owner and revocation state. It signs the account, bundle, product, local transaction ID and purchase time. The receipt service checks the signature with the enrolled public key. | The signed-in QA account must be bound to that simulator’s key. |
| Apple Sandbox | The receipt service verifies the purchase with Apple and checks the returned environment, bundle, transaction, product, quantity, account token and cancellation fields. | The purchasing account must be on the QA enrollment list to receive a new Sandbox credit. |
| App Store production | The receipt service verifies the production purchase with Apple and checks the same purchase and account fields. | The signed-in traveler must own the purchase. |

The cutover copies existing Sandbox entries with their original receipt keys into the account ledger. Before queuing a test payment, the app checks the account's eligibility and, for Xcode, the simulator's public key. New Xcode receipt keys include the account, transaction number and original signed purchase time in UTC milliseconds. A store reset can reuse local transaction numbers. Replaying either of the two historical purchases still resolves to its original entry.

## Enroll Tati QA

1. Select **Tati QA** by name. Use the shared **Tati** Debug scheme with `Configuration/TatiDiamonds.storekit` and `TATI_XCODE_STORE=1` for local StoreKit tests.
2. After the Debug app prepares the device, read `Library/Application Support/TatiQA/WalletPublicKey.txt` from the `app.tati.travel` simulator data container. It contains a Base64-encoded, uncompressed P-256 public key. The signing private key stays in the simulator Keychain.
3. A database administrator binds the intended QA account UUID and this public key in `tati_private.qa_wallet_accounts(owner, public_key)`. Each enrollment binds one account to one key. Compare the stored public key with the file on the designated simulator before using it. The receipt service uses its restricted lookup to verify signed submissions.
4. To check Apple Sandbox separately, select **None** for StoreKit Configuration, disable the `TATI_XCODE_STORE` Run variable and use an enrolled QA account. Record the purchase environment when verifying the result. Production checkout uses the App Store catalog.

## Historical Tati QA purchases

The original `app.tati.travel` installation on **Tati QA** (iPhone 17 Pro, iOS 26.3) recorded the following Xcode StoreKit purchases for owner `41ff3de9-3e67-4e99-98b1-e098170611c4`. Each row represents one unit of the 400-Diamond consumable. The local catalog price was USD 0.99 each.

| Xcode transaction ID | Product ID | Purchase time (UTC) | Diamonds | Corroborating evidence |
| --- | --- | --- | ---: | --- |
| `0` | `xezjmvpnojlrxfkj` | `2026-12-02T03:14:03.758Z` | 400 | The simulator’s `storekitd` recorded a quantity-one payment for this product, found it in the receipt, enumerated one unfinished purchase for this bundle and finished transaction 0 for this bundle at 03:14:05 UTC. |
| `1` | `xezjmvpnojlrxfkj` | `2026-12-03T05:38:09.762Z` | 400 | The installed app’s CMS receipt verified against Xcode’s bundled `StoreKitTestCertificate.cer`. Its in-app row contains the matching bundle, product, transaction, quantity and purchase time to the second. |

The old account-specific wallet supplied the owner and fractional timestamps. The independent StoreKit records confirmed purchase activity. The signed receipt used for transaction 1 had SHA-256 `10087e9aa88a3e771be57e83cbd97d60719ddbd0369efa3a7bfb2dc3c3f10879`. The two simulated purchases account for 800 historical Xcode test Diamonds.

## Hosted wallet verification

On December 3, 2026, the dedicated Tati database held both 400-Diamond credits for the QA owner listed above. The authenticated wallet RPC returned 800 and two activity entries. Calls using the legacy Sandbox, Production and Xcode arguments returned 800 for the same owner.

| Planner database operation | Observed result inside the rollback transaction |
| --- | --- |
| Reserve three plans | The request returned `ready`, held 25 Diamonds and left the ledger balance at 800. |
| Complete three results | The request returned `complete` with all three results. The ledger balance was 775. |
| Repeat completion for the same request | The same results were returned. The ledger contained one matching debit and the balance was 775. |
| Release a second reservation after a simulated generation failure | The request returned `released`, removed the reservation and left the balance at 775. |

The verification rolled back both planner requests together. A fresh database read found exactly two credits, 800 Diamonds and zero planner requests for this owner. This check exercised the hosted database functions directly. It made no request to Groq and involved no Apple Sandbox or App Store payment.

The updated Debug app ran on Tati QA (iPhone 17 Pro, iOS 26.3). Its wallet UI test opened My Wallet, observed 800 Diamonds, checked both +400 entries in Recent activity and returned to the recharge screen. It did not place a new order.
