# ITSAGO app audit

Branch `feature/animated-interviewer`, December 2026. Static review of `lib/`, `firestore.rules`,
`pubspec.yaml`, the Android config and the git history, plus walking each flow through the code.
Cloud Functions source is **not in this repository**, so server behaviour (promo codes, sponsor
reports, deletion, Gemini prompts) is described only from how the app calls it.

**Key:**
- Priority: **P0** broken, crash, security, privacy or store-rejection risk; **P1** clearly hurts
  users or trust; **P2** polish.
- Effort: S, M, L.
- Risk: risk of making the fix.
- ⚑ = needs the owner's decision under the "stop and ask" rules. Not changed.

## Top 10 improvements (by impact on users and the business)

| # | Finding | Why it matters |
|---|---|---|
| 1 | **SEC-1/SEC-2** Upload keystore, its password file, certificate and plaintext passwords are committed to git ⚑ | Anyone with repo access can sign builds as ITSAGO. Rotating the upload key through Play Console is the only full fix. |
| 2 | **SEC-3** `purchase_log` is readable by every signed-in user and stores `userEmail` and purchase tokens ⚑ | Personal data leak (POPIA) and token harvesting |
| 3 | **PRIV-1** Sign-in consent didn't mention that CVs, answers and coach chats go to Google Gemini (Apple 5.1.2(i), POPIA s18) | Store rejection risk; consent not informed |
| 4 | **SEC-4** `revoked_devices` is world-readable and any signed-in user can write any device's flag ⚑ | Users can un-revoke their own device or revoke someone else's |
| 5 | **STORE-1** Terms show "[REQUIRES LEGAL REVIEW…]" and "[TO CONFIRM…]" text to users ⚑ | Store rejection and legal exposure |
| 6 | **SEC-5** Firestore validation on `sessions` and `cvs` is bypassed: a broader `allow write` sits beside the strict `allow create` ⚑ | POPIA data-minimisation and retention checks aren't enforced |
| 7 | **UX-1** Every launch waits on a fixed 2.9 s splash animation (up to 8 s more on slow networks) | First impression and time-to-practice on budget phones |
| 8 | **A11Y-1** Large text breaks fixed-height buttons (114 fixed heights), and the side menu can't scroll | Overflow on small phones or at large text sizes |
| 9 | **PRIV-3** Four different support and privacy contact emails, and a retention promise that contradicts the 30-day purge ⚑ | POPIA requires one correct Information Officer contact and accurate retention terms |
| 10 | **CODE-1** About 3,000 lines of unreachable screens (Resources, Drill, Interview mode, two consent screens) and dead "R29" upsell notifications ⚑ | Maintenance cost, confusion, risk of shipping stale prices |

**Counts:**
- P0: 7 found; 1 fixed (PRIV-1), 1 partly fixed (SEC-1), 5 need a decision.
- P1: 24 found (including DATA-3, found during the batches); 11 fixed, 4 partly fixed, 9 open (mostly need a decision).
- P2: 27 rows (including Info and OK rows); 6 fixed, 1 partly fixed, 1 audit correction, 19 open, info or OK.

Fix status is tracked in the **Status** column below and summarised in the final report.

---

## 1. Security

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| SEC-1 | P0 | The upload keystore `upload-keystore-new.jks`, `keystore-details.txt` and `upload_certificate.pem` are tracked, and are in the history since they were added | repo root | M | high | ⚑ Ask Google Play support to **reset the upload key**, then stop tracking these files. History rewrite is optional once the key is rotated. | **Partly fixed, Batch 1** (`ec5dff8`): keys, `key.properties`, `.env` and service-account files are now git-ignored. Untracking, history clean-up and key rotation: ⚑ |
| SEC-2 | P0 | Store and key passwords are in plain text in `android/app/build.gradle` (values not repeated here) | `android/app/build.gradle` | S | medium | ⚑ Move them to an ignored `key.properties` (Flutter's standard). This touches signing, so it needs your OK. | Open ⚑ |
| SEC-3 | P0 | `purchase_log`: `allow read: if request.auth != null` exposes every user's `userEmail`, `purchaseToken` and `deviceId`. `create` needs no sign-in. | `firestore.rules`, `lib/purchase_service.dart:141` | M | medium | ⚑ Make it server-only. Stop writing `userEmail` from the client. The device fraud check should move server-side. | Open ⚑ |
| SEC-4 | P0 | `revoked_devices`: `allow read: if true`, and any signed-in user may create or update any id | `firestore.rules` | S | medium | ⚑ Make it server-only, written by `deleteMyAccount`. | Open ⚑ |
| SEC-5 | P0 | `users/{uid}/sessions` and `cvs` combine `allow read, write, delete` with a validated `allow create`. Rules are OR'd, so validation and the `retentionExpiry` read limit never apply. | `firestore.rules` | S | medium | ⚑ Split into `create` (validated) and `update, delete` (owner), and drop the broad `write`. | Open ⚑ |
| SEC-6 | P1 | The `admin` rule still lists `your-admin-email@example.com`, so nobody has admin access. Safe, but the admin console can't work. | `firestore.rules` | S | low | ⚑ Put the real admin email in, or delete the rule if unused. | Open ⚑ |
| SEC-7 | P1 | The user document is fully writable by its owner, including the `activity` counters that sponsor reports read. A user could inflate their own counts. | `firestore.rules`, `lib/analytics_service.dart:28` | M | medium | ⚑ Count server-side, or restrict writable fields. | Open ⚑ |
| SEC-8 | P1 | App Check is disabled (commented out), so callable functions (`callGemini`, `synthesizeSpeech`, `transcribeAudio`) can be called by any client with the public config. That's a cost-abuse risk. | `lib/main.dart:84` | M | medium | ⚑ Re-enable with Play Integrity and App Attest after registering debug tokens, enforcing gradually. | Open ⚑ |
| SEC-9 | P2 | Firebase API keys in `firebase_options.dart` and `google-services.json` are public client identifiers (not secrets), but should be restricted by app in Google Cloud | `lib/firebase_options.dart` | S | low | Add Android and iOS app restrictions to the keys in Cloud Console. | Open (console task) |

## 2. Privacy and POPIA

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| PRIV-1 | P0 | The sign-in consent covered camera, mic and profile but not sharing CVs, answers and coach chats with Google Gemini (third-party AI). Apple 5.1.2(i) requires disclosure and permission. | `lib/auth_screen.dart:328` | S | low | Name Gemini and what is sent in the consent text, matching the Privacy Policy | **Fixed, Batch 1** (`b5a95c7`). ⚑ Re-consent for existing users is a flow change: recommend a one-time sheet. |
| PRIV-2 | P1 | `about_screen` says "We combine Claude AI and Gemini", the coach prompt tells the AI to hide which model it is, and the Privacy Policy says Gemini only | `lib/about_screen.dart:192`, `lib/ai_coach_screen.dart:202` | S | low (copy) / ⚑ (prompt) | Make the About text accurate (Gemini). ⚑ Changing the coach's identity prompt affects AI output, so it needs your decision. | About text: **fixed, Batch 6** (`721bc03`). Coach identity prompt: ⚑ |
| PRIV-3 | P1 | Contacts disagree: `support@itsago.ai`, `support@itsago.app`, `support@itsago.co.za` and a personal-name address in the Terms. The Terms say data is "retained as long as your account is active", but CVs are purged after 30 days. | `about_screen`, `privacy_rights_screen`, `privacy_policy_detail_screen`, `terms_screen` | S | low | ⚑ Choose one support and Information Officer address, and align the retention wording | Open ⚑ |
| PRIV-4 | P1 | The Privacy Policy points to "Settings (Manage my data)", but there is no Settings screen; it's **My Data & Privacy** in the side menu | `lib/privacy_policy_detail_screen.dart:81` | S | low | Fix the wording | **Fixed, Batch 6** (`721bc03`) |
| PRIV-5 | P2 | The promo code text is sent to Analytics (`promo_redeemed.code`). It's fine for sponsor codes, but a per-person code would be an identifier. | `lib/analytics_service.dart:52` | S | low | ⚑ Send a code *campaign* or prefix instead of the full code (changes sponsor reporting) | Open ⚑ |
| PRIV-6 | P2 | Logging is good: `appLog` is debug-only, the one release `debugPrint` carries store error codes only, and Crashlytics messages have no personal data | `lib/app_log.dart` | - | - | Keep it | OK |
| PRIV-7 | P2 | Account deletion inside the app exists (`deleteMyAccount`, Apple 5.1.1(v)) with a Crashlytics non-fatal on failure | `lib/privacy_rights_screen.dart` | - | - | Verify on device that it removes Auth, Firestore and Storage data | Not yet device verified |

## 3. App Store and Play compliance

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| STORE-1 | P0 | The Terms show bracketed placeholders to users ("[REQUIRES LEGAL REVIEW…]", "[TO CONFIRM WITH LEGAL/BILLING…]"), and the jurisdiction and liability cap are marked as placeholders | `lib/terms_screen.dart:261-281` | S | ⚑ legal | ⚑ Get legal sign-off on the wording, then remove the markers. I didn't edit legal text. | Open ⚑ |
| STORE-2 | P1 | "find it under your phone's Play Store / App Store account menu" shows both stores on both platforms (Apple 2.3.10) | `lib/main_menu_screen.dart:558` | S | low | Name only the current platform's store | **Fixed, Batch 1** (`b27e0a5`) |
| STORE-3 | P2 | Promo codes are hidden on iOS (3.1.1) ✓; Restore purchase, Terms and Privacy links are on the paywall ✓; prices come from the store ✓ | `lib/paywall.dart` | - | - | Keep. Risk note: sponsor and promo codes that unlock Premium on Android are fine for Play. On iOS, any server-granted Premium via `premium_grants` that came from an Android code still unlocks iOS features. Apple treats unlocking digital content without IAP as 3.1.1 risk. | ⚑ Decision: keep cross-platform grants or limit them to the platform redeemed |
| STORE-4 | P2 | The legal-text "Subscriptions…through the App Store or Google Play" in the Terms and Privacy Policy is acceptable in legal text, but simpler if platform-specific | `terms_screen`, `privacy_policy_detail_screen` | S | ⚑ legal | Leave for legal review | Open ⚑ |

## 4. Data correctness

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| DATA-1 | P1 | **Confirmed:** sponsor activity counters `users/{uid}.activity.{cvBuilds, cvExports, coachMessages}` are lifetime `FieldValue.increment(1)` totals with no timestamp. The nightly report can't separate activity before and after a code was redeemed. | `lib/analytics_service.dart:28-36` | M | ⚑ backend | ⚑ Also write dated counters (e.g. `activity_by_day.{yyyymmdd}.cvBuilds`) or event docs, and have the report filter from `redeemedAt`. Needs a server change and a data-structure change. | Open ⚑ |
| DATA-2 | P2 | Client writes to `users/{uid}/subscriptions` and `fraud_flags` are denied by the rules, so they fail silently (the one-time purchase path) | `lib/purchase_service.dart:162,210` | S | low | Part of CODE-1 cleanup ⚑ | Open ⚑ |
| DATA-3 | P1 | Progress chart showed the *oldest* ten sessions once there were more than ten; a missing field in one answer threw and lost the whole session save; an empty interview gave NaN | `lib/progress_service.dart` | S | low | Take the newest ten, then reverse; null-safe totals | **Fixed, Batch 3** (`bcfd79c`), found during the batches |

## 5. Reliability

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| REL-1 | P1 | No offline detection before starting an interview or CV generation: a user with no data waits for timeouts (transcription 90 s, Gemini default 60 s) | `interview_manager.dart`, `ats_cv_builder_screen.dart`, `cv_build_flow_screen.dart` | M | medium | Check connectivity before starting, and show "You're offline" with Retry | **Fixed, Batch 3** (`aa01d64`, `a9f239f`, `4d7ad7e`): offline message before interviews and in CV builder errors, no new package |
| REL-2 | P1 | On a startup failure the user sees raw exception text ("Init failed: …") | `lib/main.dart`, `lib/splash_screen.dart` | S | low | Friendly message plus Try again, with the error going to Crashlytics | **Fixed, Batch 1** (`dc15b5a`) |
| REL-3 | P2 | The contact-details dialog creates a `TextEditingController` that's never disposed, and accepts any text as an email or phone number | `lib/ats_cv_builder_screen.dart:1178` | S | low | Dispose on close; basic format validation | **Fixed, Batch 6** (`93b42cb`) |
| REL-4 | P2 | `ErrorApp`'s fallback has no retry path | `lib/main.dart` | S | low | Covered by REL-2 | **Fixed, Batch 1** (`dc15b5a`) |
| REL-5 | P2 | Controllers and timers are disposed in every screen checked; duplicate taps are guarded by `_loading`/`_busy` flags on auth, paywall and CV flows | many | - | - | OK | OK |

## 6. Performance and size

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| PERF-1 | P1 | Splash always runs a fixed 2.9 s sequence before checking readiness, then waits up to 8 s for background startup | `lib/splash_screen.dart:59` | S | low | Navigate as soon as startup is ready, after a short minimum (about 1.2 s) | **Fixed, Batch 4** (`0052c30`) |
| PERF-2 | P1 | `assets/logo.png` (1254×1254, 1.3 MB) is bundled but never used in `lib/`; it's only the launcher-icon source | `pubspec.yaml` | S | low | Remove it from `flutter: assets` (keep the file for icon generation) | **Fixed, Batch 4** (`83b399e`): APK 94.6 MB to 93.3 MB |
| PERF-3 | P2 | The release APK is about 94.6 MB as a universal APK (3 ABIs, ML Kit face detection, WebView). Play's AAB serves one ABI, so downloads are smaller. | build | S | low | Ship AAB to Play (already done via Codemagic). For sideloading use `--split-per-abi`. | Info |
| PERF-4 | P2 | Stray images `PICS.png`, `logo1.png` and `logo2.png` (3.8 MB) are in the repo but not bundled | `assets/` | S | low | ⚑ Delete if unused (file deletion) | Open ⚑ |
| PERF-5 | P2 | `fontFamily: 'Arial'` isn't bundled; Android falls back to Roboto. Harmless, but misleading. | `lib/app_theme.dart:352` | S | low | Leave as is (changing fonts changes the look) or bundle a font later | Info |
| PERF-6 | P2 | Startup work is already deferred behind the splash (`AppStartup.ready`), and the subscription and notification init can't block the first frame | `lib/main.dart` | - | - | OK | OK |

## 7. Visual consistency

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| VIS-1 | P1 | The central design system exists (`AppColors`, `AppText`, `AppShadows`, `AppBorders`, `AppDecorations`, `AppWidgets`), but there are no spacing or radius tokens, and 153 hard-coded `Color(0x…)` remain (most in `ats_cv_builder_screen`, `interview_screen`, `cv_library_screen` and `main_menu_screen`) | `lib/app_theme.dart` and screens | M | low | Add `AppSpacing`/`AppRadius`; replace duplicates of brand colours with tokens | **Fixed, Batch 2** (`b7bcb10`, `1765c79`): spacing, radius and size tokens; adopted in menu, interview and CV builder. Other screens can move over gradually. |
| VIS-2 | P2 | `main_menu_screen` redefines the whole palette as private constants | `lib/main_menu_screen.dart:19` | S | low | Alias to `AppColors` | **Fixed, Batch 2** (`1765c79`) |
| VIS-3 | P2 | The drawer footer shows a hard-coded "v1.0.1" (the app is 1.0.8) | `lib/main_menu_screen.dart:700` | S | low | Remove the stale number (no package to read the real one) | **Fixed, Batch 6** (`721bc03`) |
| VIS-4 | P2 | No dark mode. That's acceptable: the brand is a light "poster" style. | `lib/app_theme.dart` | L | medium | Not recommended now | Info |
| VIS-5 | P2 | Snackbars are styled ad hoc per screen | many | S | low | A theme-level `snackBarTheme` | Audit correction: `snackBarTheme` already exists in `AppTheme`. No change needed. |

## 8. UX quality

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| UX-1 | P1 | See PERF-1 (fixed splash wait) | `splash_screen.dart` | S | low | | **Fixed, Batch 4** (`0052c30`) |
| UX-2 | P1 | The notification permission prompt appears on the splash, before onboarding explains the app | `lib/splash_screen.dart:79` | S | ⚑ permissions | ⚑ Ask after the first completed interview or in onboarding | Open ⚑ |
| UX-3 | P1 | 128 `GestureDetector` taps vs 2 `InkWell`: no visual or haptic press feedback on most buttons | screens | M | low | A shared pressable with press-down feedback; haptics on primary CTAs | **Partly fixed, Batch 3** (`54ac23f`, `d80ae31`): haptics on drawer items and primary buttons. Other buttons unchanged. |
| UX-4 | P1 | The side menu is a non-scrolling `Column` with a `Spacer`: overflow on short phones or at large text | `lib/main_menu_screen.dart:567` | S | low | Make it scrollable | **Fixed, Batch 3** (`54ac23f`) |
| UX-5 | P2 | Error copy is generally friendly and local ("Eish…") ✓ | | | | Keep | OK |

## 9. Accessibility

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| A11Y-1 | P1 | 114 fixed heights of 30 to 46 dp around text overflow at large font sizes; there's no app-wide limit on text scaling | screens | M | low | An app-wide cap of 1.5× text scaling as a safety net, plus fixes to the worst screens | **Partly fixed, Batch 3** (`52ab4bd`, `54ac23f`): text capped at 1.5x, drawer scrolls. Fixed heights on other screens not checked one by one. |
| A11Y-2 | P1 | Only 12 `Semantics` widgets: icon-only buttons (e.g. back buttons, the menu icon) have no labels | screens | M | low | Label icon-only buttons | **Partly fixed, Batch 3** (`54ac23f`, `d80ae31`): shared back button and drawer items labelled |
| A11Y-3 | P1 | Shared back button is 38×38 (under 48 dp) | `lib/app_theme.dart:225` | S | low | 48 dp hit area, same visual size | **Fixed, Batch 3** (`d80ae31`) |
| A11Y-4 | P2 | Contrast: `AppColors.dim` (#7A7469) on cream (#EDE8DC) is about 3.9:1, under AA for small body text | `app_theme.dart` | S | low | Darken `dim` slightly (#6B655B is about 4.9:1) | **Fixed, Batch 2** (`b7bcb10`): #6B655B, 4.7:1 on cream |

## 10. Code quality

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| CODE-1 | P1 | Unreachable files (never imported): `resources_screen.dart` (1,129 lines), `drill_session_screen.dart` (785), `interview_mode_screen.dart`, `popia_consent_dialog.dart` and `privacy_consent_screen.dart`, about 2,500 lines in all | `lib/` | S | low | ⚑ Delete (file deletions need OK). **Note:** "Resources" is listed as a flow but has no entry point. Decide whether to restore it in the menu or delete it. | Open ⚑ |
| CODE-2 | P1 | Dead "R29" upsell notifications (`onCVBuilt`, `onWeeklyLimitReached`, `schedulePremiumReminder` have no callers) with old prices | `lib/notification_service.dart:367-425` | S | low | ⚑ Delete (pricing-adjacent) | Open ⚑ |
| CODE-3 | P1 | One-time purchase code in `purchase_service.dart` writes to collections the rules deny | `lib/purchase_service.dart` | M | ⚑ purchases | ⚑ Remove with the one-time products | Open ⚑ |
| CODE-4 | P2 | Very large files: `ats_cv_builder_screen` (1,898 lines), `interview_manager` (1,307), `interview_screen` (1,254), `upgrade_premium_screen` (1,184) | | L | medium | Split by section over time; not in this pass (risk outweighs benefit) | Deferred |
| CODE-5 | P2 | `speakFaceWarning` in `audio_speech_manager` is unused | | S | low | Leave (speech code is stop-and-ask) | Info |
| CODE-6 | P2 | Tests exist for scoring, ATS, CV documents, questions, turn detection and the interviewer. None cover access rules (`access_service`), store config or SA data. | `test/` | S | low | Add tests for pure logic | **Partly fixed, Batch 5** (`bcfd79c`, `aa01d64`, `0965070`, `93b42cb`): progress, network check, onboarding data, contact dialog. `access_service` needs a refactor of Premium logic first: ⚑ |
| CODE-7 | P2 | State management is consistent within each layer (`setState` plus singletons and services); no change needed | | - | - | | OK |

## 11. Copy and tone

| ID | P | Finding | File(s) | Effort | Risk | Recommendation | Status |
|---|---|---|---|---|---|---|---|
| COPY-1 | P2 | The tone is warm and local (Sanibonani, Asiye, Eish), which suits young South African job seekers ✓ | | | | Keep | OK |
| COPY-2 | P2 | Mixed use of "CV" and "resume", and "Premium" vs "PREMIUM", in places | | S | low | Use "CV" and "Premium" (SA English) | Open (not done) |
| COPY-3 | P2 | About-screen AI claim (PRIV-2) | | S | low | | **Fixed, Batch 6** (`721bc03`) |

## Flows walked

| Flow | Notes |
|---|---|
| First launch and onboarding | splash (PERF-1, UX-2) → onboarding → purpose selection → profile setup |
| Sign-up and login | Google, Microsoft and Apple (iOS-first, per 4.8). Consent is required before any provider (PRIV-1). |
| Home and menu | cards and drawer (UX-4, VIS-3, STORE-2) |
| Interview | setup → waiting room → Lizzy → results. Offline: REL-1. Animated interviewer: see `docs/animated-interviewer.md`. |
| CV builder | build or revamp → ATS score → designs → PDF and Word export and share (REL-1, REL-3) |
| AI coach | Gemini through a Cloud Function (PRIV-2). Offline error handled. |
| Paywall and upgrade | store prices only, Restore, Terms and Privacy links, promo hidden on iOS (STORE-3) |
| Promo codes | Android only, through `redeemPromoCode` (PRIV-5, DATA-1) |
| Resources | **No entry point** (CODE-1) |
| Settings, Terms, Privacy, deletion | no Settings screen (PRIV-4). Terms placeholders (STORE-1). Deletion OK (PRIV-7). |
| Notifications | permission at splash (UX-2); dead upsells (CODE-2) |
| Errors and offline | REL-1, REL-2 |
| Logout | in My Data & Privacy |
