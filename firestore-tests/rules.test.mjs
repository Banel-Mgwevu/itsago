// Firestore rules tests (emulator only; project "demo-itsago" never
// reaches the real database).
import { test, before, after, beforeEach } from 'node:test';
import { readFileSync } from 'node:fs';
import {
  initializeTestEnvironment, assertFails, assertSucceeds,
} from '@firebase/rules-unit-testing';
import { doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs, query, where, serverTimestamp } from 'firebase/firestore';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-itsago',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(async () => { await env?.cleanup(); });
beforeEach(async () => {
  await env.clearFirestore();
  // Seed as the server (rules bypassed), like Cloud Functions do.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'purchase_log/tok1'), {
      purchaseToken: 'tok1', productId: 'p', platform: 'android',
      userId: 'alice', userEmail: 'alice@example.com', timestamp: 1,
    });
    await setDoc(doc(db, 'revoked_devices/devA'), { deviceId: 'devA', revoked: true, userId: 'alice' });
    await setDoc(doc(db, 'revoked_devices/devNoOwner'), { deviceId: 'devNoOwner', revoked: true });
    await setDoc(doc(db, 'users/alice/subscriptions/premium'), { isPremium: true });
  });
});

const alice = () => env.authenticatedContext('alice').firestore();
const bob = () => env.authenticatedContext('bob').firestore();
const anon = () => env.unauthenticatedContext().firestore();

// ── purchase_log: server-only ──────────────────────────────────
test('purchase_log: nobody can read an entry, not even its owner', async () => {
  await assertFails(getDoc(doc(bob(), 'purchase_log/tok1')));
  await assertFails(getDoc(doc(alice(), 'purchase_log/tok1')));
  await assertFails(getDoc(doc(anon(), 'purchase_log/tok1')));
});

test('purchase_log: cannot be listed or queried (no email harvesting)', async () => {
  await assertFails(getDocs(collection(bob(), 'purchase_log')));
  await assertFails(getDocs(query(collection(bob(), 'purchase_log'), where('deviceId', '==', 'x'))));
});

test('purchase_log: clients cannot create, update or delete', async () => {
  const entry = { purchaseToken: 'tok2', productId: 'p', platform: 'android', timestamp: 1 };
  await assertFails(setDoc(doc(anon(), 'purchase_log/tok2'), entry));
  await assertFails(setDoc(doc(alice(), 'purchase_log/tok2'), { ...entry, userId: 'alice' }));
  await assertFails(updateDoc(doc(bob(), 'purchase_log/tok1'), { userId: 'bob' }));
  await assertFails(deleteDoc(doc(alice(), 'purchase_log/tok1')));
});

// ── revoked_devices: owner-read, server-write ──────────────────
test('revoked_devices: the owner can read their own device record', async () => {
  await assertSucceeds(getDoc(doc(alice(), 'revoked_devices/devA')));
});

test('revoked_devices: other users and signed-out users cannot read it', async () => {
  await assertFails(getDoc(doc(bob(), 'revoked_devices/devA')));
  await assertFails(getDoc(doc(anon(), 'revoked_devices/devA')));
  await assertFails(getDoc(doc(alice(), 'revoked_devices/devNoOwner')));
  await assertFails(getDocs(collection(bob(), 'revoked_devices')));
});

test('revoked_devices: nobody can un-revoke, revoke or delete from the app', async () => {
  await assertFails(updateDoc(doc(alice(), 'revoked_devices/devA'), { revoked: false }));
  await assertFails(setDoc(doc(bob(), 'revoked_devices/devA'), { deviceId: 'devA', revoked: false }));
  await assertFails(setDoc(doc(bob(), 'revoked_devices/devNew'), { deviceId: 'devNew', revoked: true }));
  await assertFails(deleteDoc(doc(alice(), 'revoked_devices/devA')));
});

// ── Regression: unchanged rules still behave ───────────────────
test('regression: users read their own subscription, never write it', async () => {
  await assertSucceeds(getDoc(doc(alice(), 'users/alice/subscriptions/premium')));
  await assertFails(getDoc(doc(bob(), 'users/alice/subscriptions/premium')));
  await assertFails(setDoc(doc(alice(), 'users/alice/subscriptions/premium'), { isPremium: true }));
});

test('regression: users can still write their own profile and sessions', async () => {
  await assertSucceeds(setDoc(doc(alice(), 'users/alice'), { name: 'Alice' }));
  // Session payloads are covered in detail in limits.test.mjs.
  await assertSucceeds(setDoc(doc(alice(), 'users/alice/sessions/s1'),
    { timestamp: serverTimestamp(), company: 'X', overallConfidence: 70, questions: [] }));
  await assertFails(setDoc(doc(bob(), 'users/alice/sessions/s2'),
    { timestamp: serverTimestamp(), company: 'X', overallConfidence: 70, questions: [] }));
});
