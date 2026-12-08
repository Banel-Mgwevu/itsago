// Validation rules for users/{uid}/sessions and users/{uid}/cvs.
// Payloads below copy what each released app version writes
// (progress_service.dart and cv_storage_service.dart), so older apps
// still in use keep working.
import { test, before, after, beforeEach } from 'node:test';
import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import {
  doc, setDoc, addDoc, updateDoc, deleteDoc, getDoc, getDocs, collection, query, orderBy, limit, where,
  serverTimestamp, Timestamp,
} from 'firebase/firestore';

let env;
before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-itsago',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(async () => { await env?.cleanup(); });
beforeEach(async () => { await env.clearFirestore(); });

const alice = () => env.authenticatedContext('alice').firestore();
const bob = () => env.authenticatedContext('bob').firestore();
const days = (n) => Timestamp.fromDate(new Date(Date.now() + n * 86400000));

// ── Sessions ───────────────────────────────────────────────────
const question = (extra = {}) => ({ q: 'Tell me about yourself', confidence: 72.5, fillers: 2, words: 120, sentiment: 'Positive', ...extra });
const session = (questions) => ({
  timestamp: serverTimestamp(), company: 'Absa', jobTitle: 'Graduate Analyst',
  overallConfidence: 72.5, totalFillers: 2, totalWords: 120, avgWordsPerSecond: 2.1,
  questionCount: questions.length, topStrength: 'Clear examples', topImprovement: 'Fewer fillers',
  questions,
});
const sessions = (db) => collection(db, 'users/alice/sessions');

test('sessions: payload from 1.0.2 to 1.0.4 (no "scored")', async () => {
  await assertSucceeds(addDoc(sessions(alice()), session([question()])));
});

test('sessions: payload from 1.0.6 to 1.0.8 (with "scored", null confidence)', async () => {
  await assertSucceeds(addDoc(sessions(alice()), session([question({ scored: true }), question({ scored: false, confidence: null })])));
});

test('sessions: empty interview with NaN pace (1.0.6+) still saves', async () => {
  await assertSucceeds(addDoc(sessions(alice()), { ...session([]), overallConfidence: 0, avgWordsPerSecond: NaN }));
});

test('sessions: rejects other users, extra fields, fake timestamps and oversize data', async () => {
  await assertFails(addDoc(collection(bob(), 'users/alice/sessions'), session([question()])));
  await assertFails(addDoc(sessions(alice()), { ...session([question()]), isPremium: true }));
  await assertFails(addDoc(sessions(alice()), { ...session([question()]), timestamp: days(-400) }));
  await assertFails(addDoc(sessions(alice()), { ...session([question()]), company: 'x'.repeat(201) }));
  await assertFails(addDoc(sessions(alice()), session(Array.from({ length: 51 }, () => question()))));
  await assertFails(addDoc(sessions(alice()), { ...session([question()]), overallConfidence: 'high' }));
});

test('sessions: cannot be edited; owner can read, list and delete', async () => {
  const ref = doc(alice(), 'users/alice/sessions/s1');
  await assertSucceeds(setDoc(ref, session([question()])));
  await assertFails(updateDoc(ref, { overallConfidence: 100 }));
  await assertSucceeds(getDoc(ref));
  await assertSucceeds(getDocs(query(sessions(alice()), orderBy('timestamp', 'desc'), limit(30))));
  await assertFails(getDoc(doc(bob(), 'users/alice/sessions/s1')));
  await assertSucceeds(deleteDoc(ref));
});

// ── CVs ────────────────────────────────────────────────────────
const score = { score: 64, breakdown: { keywords: 60 } };
const cvOld = () => ({ // 1.0.2 to 1.0.7
  company: 'Absa', jobTitle: 'Analyst', timestamp: serverTimestamp(), retentionExpiry: days(30),
  beforeScore: score, afterScore: score, dataSubjectUid: 'alice',
  processingPurpose: 'ats_optimisation', thirdPartyProcessors: ['anthropic_claude_api'],
  dataMinimised: true, designIndex: 2, cvName: 'Thandi M', cvHeadline: 'Data analyst',
  cvSkills: ['SQL', 'Excel'], cvSummary: 'Analyst with two years of experience.',
});
const cvBuild108 = () => ({ ...cvOld(), source: 'build', processingPurpose: 'cv_builder', thirdPartyProcessors: [], beforeScore: null, afterScore: null });
const cvRevampNow = () => ({ ...cvOld(), source: 'revamp', thirdPartyProcessors: ['google_gemini_api'] });
const cvs = (db) => collection(db, 'users/alice/cvs');

test('cvs: payloads from 1.0.2 to 1.0.7, 1.0.8 (build) and current (revamp) all save', async () => {
  await assertSucceeds(addDoc(cvs(alice()), cvOld()));
  await assertSucceeds(addDoc(cvs(alice()), cvBuild108()));
  await assertSucceeds(addDoc(cvs(alice()), cvRevampNow()));
});

test('cvs: a phone clock up to 2 days fast still saves; longer retention is refused', async () => {
  await assertSucceeds(addDoc(cvs(alice()), { ...cvOld(), retentionExpiry: days(31.5) }));
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), retentionExpiry: days(90) }));
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), retentionExpiry: '2099-01-01' }));
});

test('cvs: rejects wrong subject, purpose, minimisation flag, raw text and other users', async () => {
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), dataSubjectUid: 'bob' }));
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), processingPurpose: 'marketing' }));
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), dataMinimised: false }));
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), rawCvText: 'full CV text' }));
  await assertFails(addDoc(cvs(alice()), { ...cvOld(), cvSummary: 'x'.repeat(5001) }));
  await assertFails(addDoc(collection(bob(), 'users/alice/cvs'), cvOld()));
});

test('cvs: only the design can change later; retention cannot be extended', async () => {
  const ref = doc(alice(), 'users/alice/cvs/c1');
  await assertSucceeds(setDoc(ref, cvRevampNow()));
  await assertSucceeds(updateDoc(ref, { designIndex: 4 }));
  await assertFails(updateDoc(ref, { retentionExpiry: days(365) }));
  await assertFails(updateDoc(ref, { designIndex: 4, cvSummary: 'changed' }));
  await assertFails(updateDoc(ref, { designIndex: 99 }));
});

test('cvs: owner can list, run the purge query and delete; others cannot read', async () => {
  const ref = doc(alice(), 'users/alice/cvs/c1');
  await assertSucceeds(setDoc(ref, cvOld()));
  await assertSucceeds(getDocs(query(cvs(alice()), orderBy('timestamp', 'desc'), limit(20))));
  await assertSucceeds(getDocs(query(cvs(alice()), where('retentionExpiry', '<', Timestamp.now()))));
  await assertFails(getDoc(doc(bob(), 'users/alice/cvs/c1')));
  await assertSucceeds(deleteDoc(ref));
});
