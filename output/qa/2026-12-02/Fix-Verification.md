# Tati repair verification

December 2, 2026. Tested on Tati QA, iPhone 17 Pro, iOS 26.3. The original shared Tati scheme was built for the same simulator as the isolated account tests. The original functional report describes the build before these changes.

## Registration and community

| Area | Result |
| --- | --- |
| Direct registration | The repaired form retained all 18 characters in both secure fields. Direct registration returned the success alert and opened Home. A final repeat entered an extra character, deleted it, preserved the original password in both fields and recorded the current agreement revision once. |
| Reporting and blocking | The reporter lost access to the exact comment immediately. The other QA account could still read it. The parent journal and its other replies remained accessible. Settings displayed the reported text, accepted withdrawal and restored the comment. Withdrawing a report while the author was blocked kept the comment hidden. Unblocking the author while a report remained active also kept it hidden. The block list displayed the peer's nickname. Unblocking was verified from that list. |
| Replies | The stored reply referenced the parent ID. The discussion showed the original author and a text excerpt. Deleting the parent kept the surviving reply marked as a reply and the app displayed “Reply to a removed comment”. |
| Playback and accessibility | Selecting the first video by accessibility element opened the correct player. The adjacent cards measured 180 points wide at x = 16 and x = 206. The 12-second clip looped to 3 seconds after a seek near its end. Eight upward swipes visited all eight clips and returned to the first. |
| Collections and owner previews | A saved journal displayed Saved. Removing it changed the label back to Save. An owner with a pending journal saw In review, could open the private preview, and no longer saw the empty-posts message. |
| Video call permissions | The simulator's camera and microphone access error provided Open Settings and Cancel. Cancelling returned to the conversation. |
| Retired video gifts | Removed the player action, navigation destination, gifting screen and nine exclusive image sets. The database reported that a signed-in member cannot execute the gift function. Historical receipts and ledger tables were preserved. |

## Paid planning

A dedicated QA account received the authorized 70-Diamond temporary credit. Three real AI requests were initiated from the iPhone UI. Each request displayed its quantity and total before generation. Paid history was read independently from the service.

| Complete alternatives requested | Answers persisted | Recorded debit | Balance after completion |
| ---: | ---: | ---: | ---: |
| 1 | 1 | 10 | 60 |
| 3 | 3 | 25 | 35 |
| 5 | 5 | 35 | 0 |

- The first generated answer and its saved marker survived a cold relaunch. The final build reopened the five-plan batch after another cold launch. Retrying each completed request with its original ID at zero balance returned the identical answer IDs, titles and bodies. All three replays left the ledger at exactly three debits.
- A repeated save returned success at the persistence layer and kept one saved row. The iPhone showed a disabled Saved button after saving. A second signed-in QA account could not see the first account's generated history.
- All three initial attempts at zero balance were rejected before a generation or debit. The iPhone also showed the insufficient-Diamonds alert after the final balance reached zero.
- A rolled-back database test reserved the last 35 Diamonds, rejected a concurrent competing reservation, identified a repeat of the active request, rejected partial output and released the hold. No extra debit was created.
- An early five-plan attempt exposed a simulator UI layout stall before any debit. The revised planner presents recent results first and keeps generation status in a stable location above the composer. The same five-plan request completed in the repaired UI.
- The test used a temporary administrative QA ledger entry. There was no Apple purchase. The StoreKit catalog, receipt service and seven recharge tiers were outside the repair.

## Deployment and scope

The dedicated Tati Supabase project has the comment, safety, consent and metered-planning migrations. The active planner validates price consent, reserves Diamonds before contacting the AI provider and commits all answers and the corresponding debit in one database transaction. The account function accepts the updated agreement revision and supports removal of nested account media. Historical consent revisions and old saved itineraries were retained.

The two bundled agreement PDFs were regenerated from their English sources, rendered and inspected. Both are one page. Physical keyboard AutoFill, spoken VoiceOver, two-device call quality, Apple sandbox purchases and the public App Store distribution build were outside this run.

The final shared-scheme app was installed and launched under its original bundle ID on Tati QA. Both disposable QA mailboxes were confirmed absent at completion. The service returned zero test generations, ledger entries, saved plans, comments, reports and media objects for the two social and billing test identities. The isolated UI-test installations were removed.

## Recharge follow-up

On December 2, 2026, the Tati Debug Run initially had no StoreKit configuration selected. Opening My Wallet on Tati QA reproduced the empty catalog. After selecting the Tati catalog in the shared scheme and rebuilding for the same iPhone 17 Pro on iOS 26.3, the signed-in wallet showed the simulator test balance.

One UI test checked the localized price and tapped GET on each of the seven packages. All seven became selected and enabled Continue. In order of increasing Diamond quantity, the prices were $0.99, $1.99, $4.99, $9.99, $19.99, $49.99 and $99.99. The test passed with zero failures. [Highest two tiers](evidence/wallet-local-high-tiers.png)

The 400-Diamond package also opened the native Xcode payment sheet at $0.99. Closing the sheet before purchase produced the “Purchase canceled” alert. The balance was zero before and after cancellation. Completed purchases, credit delivery, the Apple sandbox and production were outside this check. [Native payment sheet](evidence/wallet-local-payment-sheet.png)
