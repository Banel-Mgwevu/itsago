import 'dart:async';
import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_version.dart';
import 'legal_versions.dart';

/// Records which Terms, Privacy Policy and AI-consent versions the user
/// accepted, and when (server time), in `users/{uid}.consents`.
class ConsentService {
  ConsentService._();

  /// Terms version this phone last saw recorded (avoids a read per launch).
  static const String prefKey = 'accepted_terms_version';

  /// The fields written to `users/{uid}` (merged; nothing else changes).
  static Map<String, dynamic> record({String? platform}) => {
        'consents': {
          'termsVersion': LegalVersions.terms,
          'privacyVersion': LegalVersions.privacy,
          'aiConsentVersion': LegalVersions.aiConsent,
          'acceptedAt': FieldValue.serverTimestamp(),
          'appVersion': kAppVersion,
          'platform': platform ?? Platform.operatingSystem,
        },
      };

  /// How long to wait for the server to confirm. The write is saved on the
  /// phone straight away and Firestore sends it when there's a connection
  /// (also after a restart), so a slow network never holds anyone up.
  static const Duration serverWait = Duration(seconds: 8);

  /// Saves the current versions for the signed-in user. Returns true once
  /// saved (on the server, or on the phone waiting to sync). Returns false
  /// only on a real error, which is logged to Crashlytics; never throws.
  static Future<bool> recordAcceptance() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      try {
        await FirebaseFirestore.instance
            .collection('users').doc(uid)
            .set(record(), SetOptions(merge: true))
            .timeout(serverWait);
      } on TimeoutException {
        _log('consent saved on the phone; will sync when online');
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, LegalVersions.terms);
      return true;
    } catch (e, st) {
      try {
        FirebaseCrashlytics.instance.recordError(e, st,
            reason: 'consent record failed', fatal: false);
      } catch (_) {}
      return false;
    }
  }

  static void _log(String m) {
    try { FirebaseCrashlytics.instance.log(m); } catch (_) {}
  }

  /// True when a signed-in user hasn't accepted the current Terms version
  /// (existing users after an update). Never true when signed out, and
  /// fails closed to "no sheet" if Firestore can't be read.
  static Future<bool> needsAcceptance() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(prefKey) == LegalVersions.terms) return false;
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
      final consents = doc.data()?['consents'];
      final accepted = consents is Map ? consents['termsVersion'] : null;
      if (accepted == LegalVersions.terms) {
        await prefs.setString(prefKey, LegalVersions.terms);
        return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
