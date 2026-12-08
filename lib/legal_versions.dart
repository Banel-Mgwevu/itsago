/// Versions of the legal texts the user agrees to. Bump these when the
/// wording changes: signed-in users then see the one-time "We've updated
/// our Terms" sheet, and the new versions are recorded in users/{uid}.
class LegalVersions {
  LegalVersions._();

  /// Terms of Use version (shown in the Terms header).
  static const String terms = '5.0';
  static const String termsLabel = 'DECEMBER 2026 · v$terms';

  /// Privacy Policy version.
  static const String privacy = '2026-12';

  /// Wording of the sign-in AI consent (Gemini, outside South Africa).
  static const String aiConsent = '2';
}
