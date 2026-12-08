# deleteMyAccount: complete, retry-safe deletion (NOT DEPLOYED)

The Cloud Functions source isn't in this repo, so this change is written
but not deployed. The new code is in `deleteMyAccount.proposed.js`, as a
drop-in replacement for the "Account deletion" block of the functions
`index.js` (the deployed copy from 2026-12-08 was used as the base).

## What changes

| | Deployed today | Proposed |
|---|---|---|
| CV files in Storage | Deleted by the app before calling the function: only the newest 20 CVs, errors ignored | Deleted by the function: everything under `users/{uid}/` |
| `users/{uid}` and subcollections | ✓ | ✓ |
| `premium_grants`, `usage`, `avatar_usage`, `purchase_tokens` | ✓ | ✓ |
| `purchase_log` (userId, userEmail) | Left behind | Deleted (`where userId == uid`) |
| `promo_codes/{CODE}/redemptions/{uid}` (uid, email) | Left behind | Deleted (each code checked by ID; no new index needed) |
| Login (Firebase Auth) | Deleted | Deleted **last** |
| If a step fails | Some data gone, account still there, nothing records it | Each step is retried 3 times. If it still fails, the user sees an error and can try again. A server-only record `deletion_requests/{uid}` stays, and the new daily job `finishAccountDeletions` (03:00 SA time) finishes it. The record is removed when everything is gone. |
| Timeout | 120 s | 300 s |

Every step can safely run again, so retries never fail on data that's already gone.

**Side effects to know about:**
- **Sponsor reports:** `buildPromoReports` counts redemption documents, so a deleted user drops out of the sponsor totals. The code's `uses` counter is not changed, so `maxUses` still counts them and a code can't be reused by deleting an account.
- **Rules:** `deletion_requests` has no rule in `firestore.rules`, so the app can't read or write it. No rule change is needed.
- **Storage permission:** the function's service account needs to be able to delete Storage objects. The default service account already can.

**Tested here** with stubs only, not against real services: a Storage failure keeps the login and the request record and deletes nothing else; the daily job then finishes; other users' `purchase_log` entries and redemptions are untouched; a repeat call is harmless.

## Deploying (from the real functions source folder)

1. Replace the `exports.deleteMyAccount = ...` block in `functions/index.js` with the contents of `deleteMyAccount.proposed.js`. `onSchedule` is already imported further up in that file.
2. Deploy only these two functions:
   ```
   firebase deploy --only functions:deleteMyAccount,functions:finishAccountDeletions --project itsago-2654e
   ```
   Never run a plain `--only functions` deploy: it can delete live functions that aren't in that folder.
3. **Test:** delete a test account that has at least one CV, one redemption and one `purchase_log` entry. Then check in the console that Storage `users/{uid}/`, `users/{uid}`, `promo_codes/*/redemptions/{uid}` and `purchase_log` are empty, and that the Auth user is gone.

**Rollback:** redeploy the previous code (the deployed copy from before the change) with the same command, and delete `finishAccountDeletions` with:
```
firebase functions:delete finishAccountDeletions --region us-central1 --project itsago-2654e
```

## App change, once the function is deployed (not applied)

In `lib/privacy_rights_screen.dart` `_deleteAccount()`:
- Remove step 1, `CVStorageService.deleteAllCVs()`. The function now deletes the files itself, so a failed call no longer leaves a user with their CVs gone but their account still there.
- Show the function's error message, which tells the user to try again.

Older app versions keep deleting CVs first, and that's harmless: the function deletes whatever is left.
