// PROPOSED - NOT DEPLOYED. Drop-in replacement for the "Account deletion"
// block in the Cloud Functions index.js (the deployed source is not in this
// repo). Replaces `exports.deleteMyAccount` and adds the daily
// `finishAccountDeletions` job. Uses only what index.js already has:
// onCall/HttpsError, onSchedule, admin, accessCache. No new packages.
// See docs/backend/deleteMyAccount-change.md.

// ── Account deletion (POPIA + Apple guideline 5.1.1(v)) ────────────
// Deletes everything we hold about the signed-in user, then the login.
//
// Never left half-done: before anything is deleted, a server-only record
// deletion_requests/{uid} is written. Every step can safely run again, and
// the login is deleted LAST. If a step fails, the user gets an error and
// can retry, and finishAccountDeletions (daily) completes any request that
// didn't finish. The record is removed once everything is gone.
// (deletion_requests has no rule in firestore.rules, so apps can't read or
// write it.)
const STORAGE_BUCKET = "itsago-2654e.firebasestorage.app";

async function withRetry(label, fn, attempts = 3) {
  let lastErr;
  for (let i = 1; i <= attempts; i++) {
    try {
      return await fn();
    } catch (e) {
      lastErr = e;
      if (i < attempts) await new Promise((r) => setTimeout(r, 500 * i));
    }
  }
  const msg = (lastErr && lastErr.message) || String(lastErr);
  throw new Error(`${label}: ${msg}`);
}

async function deleteAccountData(uid) {
  const db = admin.firestore();

  // 1. Files in Storage: every CV (original.pdf, optimised.pdf,
  //    optimised.docx) and anything else under users/{uid}/.
  await withRetry("storage", () => admin.storage().bucket(STORAGE_BUCKET)
    .deleteFiles({prefix: `users/${uid}/`, force: true}));

  // 2. users/{uid} and everything under it (cvs, sessions, subscriptions,
  //    consents...).
  await withRetry("users", () =>
    db.recursiveDelete(db.collection("users").doc(uid)));

  // 3. Server-side records keyed by uid.
  await withRetry("server docs", () => Promise.all([
    db.collection("premium_grants").doc(uid).delete(),
    db.collection("usage").doc(uid).delete(),
    db.collection("avatar_usage").doc(uid).delete(),
  ]));

  // 4. Store purchase tokens linked to this user.
  await withRetry("purchase_tokens", async () => {
    const snap = await db.collection("purchase_tokens")
      .where("uid", "==", uid).get();
    await Promise.all(snap.docs.map((d) => d.ref.delete()));
  });

  // 5. purchase_log entries written by app versions up to 1.0.6
  //    (userId + userEmail).
  await withRetry("purchase_log", async () => {
    const snap = await db.collection("purchase_log")
      .where("userId", "==", uid).get();
    await Promise.all(snap.docs.map((d) => d.ref.delete()));
  });

  // 6. Promo redemptions: promo_codes/{CODE}/redemptions/{uid} holds the
  //    uid and email. The code's `uses` counter is left alone, so a code
  //    can't be reused by deleting an account.
  await withRetry("promo redemptions", async () => {
    const codes = await db.collection("promo_codes").listDocuments();
    await Promise.all(codes.map((c) =>
      c.collection("redemptions").doc(uid).delete()));
  });
}

async function finishDeletion(uid) {
  const db = admin.firestore();
  await deleteAccountData(uid);
  accessCache.delete(uid);
  // The login goes last, so a failure above leaves the user able to retry.
  try {
    await admin.auth().deleteUser(uid);
  } catch (e) {
    if (!e || e.code !== "auth/user-not-found") throw e;
  }
  await db.collection("deletion_requests").doc(uid).delete();
}

exports.deleteMyAccount = onCall({timeoutSeconds: 300}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Login required");
  const uid = request.auth.uid;
  const db = admin.firestore();
  const {FieldValue} = admin.firestore;
  const reqRef = db.collection("deletion_requests").doc(uid);

  await reqRef.set({
    status: "in_progress",
    requestedAt: FieldValue.serverTimestamp(),
    attempts: FieldValue.increment(1),
  }, {merge: true});

  try {
    await finishDeletion(uid);
  } catch (e) {
    const msg = String((e && e.message) || e).slice(0, 500);
    await reqRef.set({status: "failed", lastError: msg,
      failedAt: FieldValue.serverTimestamp()}, {merge: true}).catch(() => {});
    console.error("deleteMyAccount: failed, will retry daily: " + msg);
    throw new HttpsError("internal",
      "We couldn't finish deleting your account. Please try again. " +
      "If it still doesn't work, we'll finish deleting it automatically " +
      "within 24 hours.");
  }
  console.log("deleteMyAccount: done");
  return {ok: true};
});

// Daily safety net: finishes any deletion that failed or was cut off
// (e.g. the phone lost connection or the function timed out).
exports.finishAccountDeletions = onSchedule(
  {schedule: "every day 03:00", timeZone: "Africa/Johannesburg",
    timeoutSeconds: 540},
  async () => {
    const db = admin.firestore();
    const {FieldValue} = admin.firestore;
    const snap = await db.collection("deletion_requests").get();
    const hourAgo = Date.now() - 60 * 60 * 1000;
    let done = 0;
    let failed = 0;
    for (const d of snap.docs) {
      const r = d.data();
      const at = r.requestedAt ? r.requestedAt.toMillis() : 0;
      // Leave very recent in-progress requests to the user's own call.
      if (r.status === "in_progress" && at > hourAgo) continue;
      try {
        await finishDeletion(d.id);
        done++;
      } catch (e) {
        failed++;
        await d.ref.set({status: "failed",
          lastError: String((e && e.message) || e).slice(0, 500),
          failedAt: FieldValue.serverTimestamp(),
          attempts: FieldValue.increment(1)}, {merge: true}).catch(() => {});
      }
    }
    console.log(`finishAccountDeletions: ${done} finished, ${failed} failed`);
  });
