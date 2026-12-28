# DiaryRoll account deletion and moderation

## Before releasing the app

- Assign a support contact for users who share their Firebase identity with the legacy meetup service. Both services use project `aimasho`. Removing an Auth identity affects the whole project.
- Keep anonymous sign-in enabled. For `app.aimasho.diary`, enable Sign in with Apple and register `https://aimasho.firebaseapp.com/__/auth/handler` as the Services ID return URL. Configure the Services ID, Team ID, Key ID and dedicated Apple private key in [Firebase Authentication](https://firebase.google.com/docs/auth/ios/apple#token_revocation). Keep keys out of Git and the app. Only the push function uses the separate `DIARY_APNS` secret.
- Run `npm run check` and `npm test` with Node 22. Start `npm run emulators:e2e`, then run `node functions/tests/diary-account-e2e.mjs` and `node functions/tests/diary-moderation-e2e.mjs` against that disposable project.

Deploy from the repository root in this order. Verify each step before continuing. The revised diary API must guard writes and maintain lookup fields before deletion becomes available.

```sh
npx firebase deploy --project aimasho --only firestore:rules,firestore:indexes
npx firebase deploy --project aimasho --only functions:sharedDiary,functions:sendDiaryActivity
npx firebase deploy --project aimasho --only functions:deleteDiaryAccount
```

Confirm that the deletion runtime can read and delete Auth users and update Firestore. Verify the `sharedDiaryDeletions.expiresAt` TTL policy and the collection-group indexes on `participants.uid` and `members.uid` are active. Missing indexes stop deletion. The first deletion scans `sharedDiaries` and `sharedDiaryHistory` once to populate `memberHashes` and `personHashes`. Each transaction checkpoints up to 20 documents in document ID order under `sharedDiaryMaintenance`. Allow for these reads and writes when testing the first deletion with a disposable account.

## Investigating deletion

`deleteDiaryAccount` accepts a POST with a Firebase bearer ID token. Apple users authenticate again within five minutes. The app sends `{"action":"checkDeletion"}` and waits for `{"allowed":true}` before attempting Apple revocation. Test successful revocation and the manual fallback on a signed iPhone.

`{"action":"deleteAccount"}` independently checks for other linked providers, legacy profile fields, device registrations, relationships and meetup or room participation. A 409 `shared-account` at either step means support must verify ownership and arrange diary-only cleanup while preserving the legacy login. Keep those records intact and avoid deleting the UID in the Auth console.

1. `sharedDiaryDeletions/{sha256(uid)}` blocks diary writes and client access to `users/{uid}`. A timeout or 503 can mean partial cleanup. Retry from the same account. Never clear an unfinished marker to restore access. A 401 requires checking authentication.
2. Owned diaries close for everyone. Permanent deletion markers retain remaining members’ hashes to prevent recreation and invalidate offline copies on sync. In other diaries the member’s photos, JPEGs and notes disappear. Shared titles, page places and stickers have no author and remain.
3. Cleanup removes diary invitations, activity references, device registrations, profile icon, quotas, restore list and moderation records involving the account. Firebase Auth deletion runs last. A hashed receipt lets the original token recover a lost success response even after token expiry, while the completed marker exists. Completed markers become eligible for [asynchronous TTL deletion](https://firebase.google.com/docs/firestore/ttl) after two hours. Investigate markers missing `expiresAt` beyond the 540-second function timeout.
4. Verify HTTP 200 with `{"deleted":true}`, local shared-cache cleanup and preservation of private diaries. Test a guest, an Apple-linked account and a second participant.

## Reviewing reports

Assign a reviewer to check `sharedDiaryReports` in the restricted Firestore console. Filter by `status == pending` and prioritize urgent cases, then the oldest `createdAt`. Review the reason and optional details, using the diary and participant IDs only as needed. No diary copy, alert or automated enforcement accompanies a report.

Escalate immediate harm promptly. Apply the moderation policy, record the outcome on the report and change its `status` to `resolved`. Preserve `parties` for deletion. Reports have no automatic expiry. Set a retention period before launch and purge closed reports on schedule. Either participant’s account deletion removes the report.

Blocking is separate. `sharedDiaryBlocks` hides existing shared diaries and their alerts from the blocker and prevents new connections in either direction. Other members retain access. Test unblocking and pending invitations. Deleting either account removes the block.

Before submission, finalize [terms and privacy disclosures](../Aimasho/Resources/), publish support contacts, assign review coverage and verify content filtering and enforcement against [App Review guideline 1.2](https://developer.apple.com/app-store/review/guidelines/#user-generated-content).

## Beta disclosures

The app reads `terms.{ko,ja,en}.txt` and `privacy.{ko,ja,en}.txt` from its bundle. Each article starts with a heading on a separate line. Leave a blank line between articles. Update all three languages when a data flow changes. The current beta directs testers to TestFlight feedback or their inviter. Before a public release, confirm the operator, contact and effective date, regional requirements, analytics settings, vendor disclosures and data retention. Provide the public privacy URL in App Store Connect. Review [Firebase data handling](https://firebase.google.com/support/privacy) and [Apple’s deletion guidance](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple) when changing providers or authorization.

The device-only Keychain keeps a confirmed deletion request until the server responds. After a successful response it holds only a receipt until the local archive is saved. If a tester lost the response and the server marker has already expired, verify deletion with the operator before troubleshooting local credentials. Preserve private diaries on the device.
