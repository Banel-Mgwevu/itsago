// users/{uid}.consents: written by ConsentService (lib/consent_service.dart)
// with set(..., merge: true) at sign-in and from the "updated Terms" sheet.
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, serverTimestamp } from 'firebase/firestore';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-itsago',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(async () => { await env?.cleanup(); });
beforeEach(async () => { await env.clearFirestore(); });

const consents = () => ({ consents: {
  termsVersion: '5.0', privacyVersion: '2026-12', aiConsentVersion: '2',
  acceptedAt: serverTimestamp(), appVersion: '1.0.8', platform: 'android',
} });

test('consents: owner can merge into a new users doc', async () => {
  const db = env.authenticatedContext('alice').firestore();
  await assertSucceeds(setDoc(doc(db, 'users/alice'), consents(), { merge: true }));
});

test('consents: merge keeps existing profile fields', async () => {
  await env.withSecurityRulesDisabled(async (c) => {
    await setDoc(doc(c.firestore(), 'users/alice'), { city: 'Durban', ageRange: '18–24' });
  });
  const db = env.authenticatedContext('alice').firestore();
  await assertSucceeds(setDoc(doc(db, 'users/alice'), consents(), { merge: true }));
  const snap = await assertSucceeds(getDoc(doc(db, 'users/alice')));
  assert.equal(snap.data().city, 'Durban');
  assert.equal(snap.data().consents.termsVersion, '5.0');
});

test('consents: re-acceptance after a version change updates the record', async () => {
  const db = env.authenticatedContext('alice').firestore();
  await assertSucceeds(setDoc(doc(db, 'users/alice'), consents(), { merge: true }));
  const next = consents(); next.consents.termsVersion = '5.1';
  await assertSucceeds(setDoc(doc(db, 'users/alice'), next, { merge: true }));
});

test('consents: another user or signed-out client cannot write or read them', async () => {
  await assertFails(setDoc(doc(env.authenticatedContext('bob').firestore(), 'users/alice'), consents(), { merge: true }));
  await assertFails(setDoc(doc(env.unauthenticatedContext().firestore(), 'users/alice'), consents(), { merge: true }));
  await env.withSecurityRulesDisabled(async (c) => { await setDoc(doc(c.firestore(), 'users/alice'), consents()); });
  await assertFails(getDoc(doc(env.authenticatedContext('bob').firestore(), 'users/alice')));
});
