# Enforcing the 30-day CV retention on the server

> **Status: for review. Nothing in this document has been deployed.**

Today the purge runs only inside the app, on startup, for the signed-in user
(`CVStorageService.purgeExpired`). Someone who never opens the app again keeps
their CVs forever. These three pieces enforce the limit on the server.

## 1. Firestore rules: validation for `sessions` and `cvs`

These are in `firestore.rules` on `feature/animated-interviewer`, with tests in
`firestore-tests/limits.test.mjs`.

| | Before | After |
|---|---|---|
| `sessions` create | Any data from the owner | Fixed field set, server timestamp, at most 50 questions, text at most 200 or 2,000 characters |
| `sessions` update | Anything | Not allowed (sessions are never edited) |
| `cvs` create | Any data from the owner (the strict rule was bypassed) | Fixed field set; `dataSubjectUid` is the owner; purpose is `ats_optimisation` or `cv_builder`; `dataMinimised == true`; `retentionExpiry` at most 32 days ahead (30 days plus 2 days of clock drift); size limits |
| `cvs` update | Anything | Only `designIndex` (0–20) |
| Read and delete | Owner | Owner (unchanged) |

- The test payloads are copied from app versions 1.0.2, 1.0.4, 1.0.6, 1.0.7, 1.0.8 and the current code, and all of them pass.
- An empty interview from 1.0.6 onwards writes `avgWordsPerSecond: NaN`, which is still accepted.
- **Risk:** a phone whose clock is more than 2 days fast can't save a CV to *My CVs*. The CV is still generated and downloadable, and the app logs the failure.

Run the tests (Java 21 is needed; Android Studio's bundled copy works):

```
firebase emulators:exec --only firestore --project demo-itsago "npm --prefix firestore-tests test"
```

Deploy, only after review:

```
firebase deploy --only firestore:rules --project itsago-2654e
```

## 2. Firestore TTL policy on `cvs.retentionExpiry`

Firestore deletes each `users/{uid}/cvs/{cvId}` record after its `retentionExpiry`,
usually within 24 hours, without needing the app to run.

```
gcloud firestore fields ttls update retentionExpiry \
  --collection-group=cvs --enable-ttl --project=itsago-2654e
```

- **Check first:** this needs the Blaze plan. TTL deletes are billed as normal deletes.
- Records without a `retentionExpiry` are never deleted. Every released version sets it.
- TTL removes the Firestore record only, not the Storage files. Step 3 covers those.
- To undo: the same command with `--disable-ttl`.

## 3. Storage lifecycle rule for CV files

The rule is in `ops/storage-lifecycle.json`. It deletes `original.pdf`, `optimised.pdf`
and `optimised.docx` under `users/`, 31 days after each file was uploaded.

```
gcloud storage buckets describe gs://itsago-2654e.firebasestorage.app --format="default(lifecycle_config)"   # back up any existing rules first
gcloud storage buckets update gs://itsago-2654e.firebasestorage.app --lifecycle-file=ops/storage-lifecycle.json
```

- **This replaces the bucket's whole lifecycle configuration.** Merge it with any existing rules before applying.
- **Limitation:** "age" counts from each file's upload. If someone changes a CV's design on day 29, the new `optimised.pdf` lives until about day 60. The Firestore record is still gone at day 30, so the file is orphaned and unreachable from the app, but it still exists. Closing that gap needs a scheduled Cloud Function that deletes files by record ID. That's a backend change, so it isn't proposed here.
- To undo: `gcloud storage buckets update gs://itsago-2654e.firebasestorage.app --clear-lifecycle`

## Order

1. Rules: independent of the other two. The tests show older app versions keep working.
2. TTL and the lifecycle rule: independent of each other, and need no app release.
