import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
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

  /// Saves the current versions for the signed-in user. Returns false if
  /// it couldn't be saved (e.g. offline); the caller may ask again later.
  static Future<bool> recordAcceptance() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      await FirebaseFirestore.instance
          .collection('users').doc(uid)
          .set(record(), SetOptions(merge: true));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, LegalVersions.terms);
      return true;
    } catch (_) {
      return false;
    }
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
