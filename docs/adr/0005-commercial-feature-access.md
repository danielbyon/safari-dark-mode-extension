---
status: accepted
---

# Equivalent features through subscription or permanent purchase

The current purchase direction is a free download with a seven-day subscription introductory trial as the primary purchase flow, plus an optional one-time permanent unlock. All paid routes provide the same application features. The Family subscription costs more because it includes Family Sharing, not because it unlocks additional appearance controls.

This revises the earlier no-commitment app-trial requirement. The owner proposed moving to Apple's subscription-trial flow to avoid the unresolved mechanism for a standalone trial in an app selling both subscriptions and a permanent unlock. A subscription trial starts an automatically renewing subscription; it must never be described as requiring a later purchase decision before charging.

## Accepted product decisions

1. The introductory trial lasts seven days. It starts through the customer's confirmed App Store subscription transaction, not merely by downloading or opening the app. Present the post-trial renewal price and billing period clearly. Eligibility follows StoreKit; there is no promise of a new trial for each device or plan change.
2. Offer an annual Individual subscription without Family Sharing and a higher-priced annual Family subscription with Family Sharing. Both grant the same app capabilities. Monthly billing was not selected; two annual subscriptions and one permanent unlock keep the purchase choice simple.
3. The optional permanent unlock includes future versions and features released within this app. It does not expire, but does not promise perpetual development or indefinite future OS compatibility.
4. Q33 accepted Family Sharing for both purchase types and then requested a premium family subscription. Therefore the permanent unlock retains Family Sharing; the premium-versus-individual distinction applies to the subscription offerings. A second individual/family lifetime product split was not requested.
5. Commercial purchasing flows belong in the containing application. Apple Guideline 4.4 excludes marketing, advertising, and in-app purchases from extensions; neutral extension access status still needs detailed UI design.

6. Accepted US launch price targets: Individual $1.99/year, Family $3.99/year, and family-shareable permanent unlock $6.99. Revisit before launch and use actual localized StoreKit prices, not hardcoded display prices.
7. Fully use Apple's StoreKit purchase, verified transaction, entitlement, renewal-state, and restoration facilities. Do not build proprietary purchasing, license verification, account, or licensing-server infrastructure. Previously verified finite access remains usable only through its original expiry. Previously verified permanent access may remain usable after an incomplete or unavailable refresh while the account context is unchanged; a complete StoreKit read, verified revocation, or established context change can retire it. Do not add a fabricated expiry or licensing lease. Preserve preferences after access ends. The extension consumes the native entitlement result, not a second purchase system.
8. Configure Apple's 16-day Billing Grace Period for paid-to-paid renewals only, not failed conversion from a free trial. Validate StoreKit grace and expiry transitions before enabling the production configuration.

9. All three purchase routes grant access on supported iPhone, iPad and Mac versions for the qualifying purchaser or eligible Family Sharing recipient. Use a universal-purchase arrangement and shared StoreKit product catalog. T5 must verify the appropriate App Store record/platform arrangement before production app and product identities are established. Identify existing permanent or family-shared access clearly before offering another purchase.
10. Configuration management (view/edit themes, site rules and preferences), the native sample preview, support, and purchase restoration remain available without active rendering access. Actual Safari webpage transformation and live webpage preview require valid access, including an eligible active trial. No real-website free rendering tier was selected.
11. Distinguish confirmed inactive access from unknown/refreshing access or bridge failure; do not present the latter as proof that the user must buy again. Previously verified access follows the accepted StoreKit validity policy without a second licensing policy. If no usable evidence exists, do not enable real-webpage rendering. On expiry, revocation, or loss of the last valid entitlement, stop transforming and restore already-open pages at the earliest platform-supported opportunity; keep preferences. Avoid routine containing-app launch requirements; T5 must prove the refresh path or identify platform constraints for owner review.

## Apple constraints and implementation direction

1. Apple explicitly supports a Family Sharing subscription alongside an individual subscription and recommends ranking them at the same subscription level. Use a single subscription group for alternatives to the same service so one customer cannot purchase both subscription plans concurrently. Family-shared access can coexist with a personally purchased subscription; entitlement handling must account for all valid access.
2. One-week introductory trials are supported. Customers can redeem one introductory offer per subscription group; actual eligibility must be checked rather than inventing a separate household eligibility rule.
3. Selecting a same-level, same-duration standard-price subscription during an introductory offer can charge the new full price immediately and end the offer. Do not promise that the remaining trial survives a plan switch. The purchase UI must explain the actual effective price and timing.
4. A non-consumable permanent purchase is independent of subscription-group switching. Do not promise that it automatically cancels an existing subscription. The transition must give clear subscription-management guidance and must not hide continued renewal.
5. Family Sharing is enabled per purchase product and cannot be disabled after enabling. Shared purchase access does not mean shared personal configuration.

## Native access evidence and revocation

The owner approved wire version 2 for explicit validity. Subscription and billing-grace evidence keeps its verified finite boundary. An eligible verified permanent purchase uses `evidence.validity = { kind: "nonExpiring" }`; finite evidence uses `evidence.validity = { kind: "finite", validUntil: <epoch milliseconds> }`. The native result does not include transaction identifiers.

The Issue #7 race correction uses wire version 3. It preserves the version 2 validity payload and adds a UUID `requestID` to each access reply. The browser accepts a reply only when its ID matches the latest request. A bridge failure invalidates that request, so a delayed reply cannot restore access even if it carries a higher revision. The native message handler is not implemented yet; the contract requires it to echo the request ID.

Only native StoreKit code may issue permanent evidence. A refund, revocation, loss of Family Sharing eligibility, or established account-context change retires the affected transaction. If another verified route still grants access, the native result must preserve that access. During one service lifetime, an unavailable or incomplete refresh may retain prior verified evidence only in the same established account context. After process or native-handler recreation, positive rows loaded from disk remain non-authoritative until a fresh verified `Transaction.currentEntitlements` read confirms each transaction. If that read is unavailable, the handler fails closed. Routine refresh does not call `AppStore.sync()`; synchronization remains an explicit restore action. The browser does not verify transactions, add an offline grace period, or schedule an expiry timer for permanent access.

The file-backed ledger uses a small `RevocationIntent` journal beside its snapshot and under the existing cross-process lock. The snapshot alone cannot carry a revocation when its write fails: a peer could reload the unchanged positive row and restore access. Publishing a compact intent first closes that gap while keeping the established lock and snapshot format; no second fallback store is added.

The intent is atomically published before the snapshot changes. Every load and update overlays pending intents as verified tombstones, and an update materializes them before applying other mutations. An intent from a retired account context remains eligible for reconciliation; context retirement alone does not discard it. The journal clears an intent only after reading back its matching tombstone from the snapshot. If journal publication fails, the observing ledger remains fail-closed, retains the unresolved invalidation in process, leaves the StoreKit transaction unfinished, and retries publication on the next refresh. A peer cannot observe an intent that shared storage did not accept; this is the explicit residual limit. The journal is the sole shared invalidation path. Deterministic tests cover first-party behavior with injected failures, peer ledgers, and a bounded child process; they do not establish filesystem reliability or StoreKit redelivery guarantees.

The service retains the affected StoreKit finish action in process memory when revocation publication fails. A later refresh finishes it only after an atomic ledger update confirms the durable verified tombstone. The ledger owns durable retry state; the service retains only the StoreKit completion action, so platform transaction objects stay outside persistence. This bookkeeping is not a second persistence channel.

The browser retains the version 1 finite and version 2 validity payloads inside a correlated request envelope; the current native producer emits version 3. Every accepted reply must match the latest request ID. Malformed evidence, unsupported versions, and conflicting results at one revision fail closed. The consumer records a safe revision before validating its version or payload, ignores older revisions, and requires a fresh matching request before restoring authority after an unusable result. Revocation timing must be measured; Safari or StoreKit may not deliver an update immediately. These decisions preserve configuration, sample preview, support, and purchase restoration when rendering access is unavailable. The current candidate evidence and its runtime limits are recorded in [Issue #7 findings](../evidence/storekit-access.md).

## Remaining decisions

Exact paywall layout, plan-transition UX, universal-purchase configuration details, entitlement refresh across the extension lifecycle, and runtime validation of offline continuity and expiry remain open. The observable access contract is accepted; any unavoidable containing-app launch requirement needs evidence and review. Launch price targets and intended billing-grace policy are accepted; recheck price availability before release. Product configuration has not been changed in App Store Connect.

## Sources

1. Owner design interview, 2026-11-23: Q10, Q18-Q19, the A1 revision, Q30-Q31, Q33, Q36, Q44-Q45 (2026-11-24), and Q71 and Q77 (2026-11-28).
2. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/), section 4.4.
3. [Apple subscription guidance](https://developer.apple.com/app-store/subscriptions/).
4. [Subscription introductory offers](https://developer.apple.com/documentation/storekit/implementing-introductory-offers-in-your-app).
5. [Set up introductory offers](https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-introductory-offers-for-auto-renewable-subscriptions).
6. [Subscription events](https://developer.apple.com/help/app-store-connect/reference/reporting/subscription-events/), crossgrades from introductory offers.
7. [Enable Family Sharing](https://developer.apple.com/news/?id=ksfkdwpr).
8. [Family Sharing configuration](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/turn-on-family-sharing-for-in-app-purchases/).
9. [Subscription status and Family Sharing](https://developer.apple.com/documentation/storekit/product/subscriptioninfo/status-swift.property).
10. [Billing Grace Period configuration](https://developer.apple.com/help/app-store-connect/manage-subscriptions/enable-billing-grace-period-for-auto-renewable-subscriptions/).
11. [App Store Connect: add platforms](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-platforms/).
