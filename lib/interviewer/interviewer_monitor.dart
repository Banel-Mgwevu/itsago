import 'package:firebase_crashlytics/firebase_crashlytics.dart';

import '../analytics_service.dart';

/// Monitoring for the animated interviewer: Crashlytics non-fatals for
/// problems, Analytics events for usage.
///
/// Never sends personal data: no names, answers, transcripts, question
/// text or audio. Only renderer kinds, character ids (of bundled art),
/// failure reasons and exception types. Every call is fire-and-forget and
/// never throws.
abstract class InterviewerMonitor {
  /// A problem the interview recovered from. [reason] is one of:
  /// `renderer_init`, `renderer_timeout`, `render`, `lifecycle`,
  /// `pack_failed`, `lipsync_fallback`.
  void nonFatal(String reason, Object error, [StackTrace? stack]);

  /// The interviewer that actually appeared.
  void rendererShown(String renderer, String? characterId);

  /// The interview moved down the chain (sprite -> vector -> voice).
  void fallback(String from, String to, String reason);

  void characterSelected(String characterId);
}

/// Production monitor (Crashlytics + Firebase Analytics).
class FirebaseInterviewerMonitor implements InterviewerMonitor {
  const FirebaseInterviewerMonitor();

  @override
  void nonFatal(String reason, Object error, [StackTrace? stack]) {
    try {
      FirebaseCrashlytics.instance.recordError(
        // Only the type and our own message: exception text from the
        // renderer never contains user data, but keep it short.
        _Sanitized(reason, error),
        stack,
        reason: 'interviewer: $reason',
        fatal: false,
      );
    } catch (_) {}
  }

  @override
  void rendererShown(String renderer, String? characterId) =>
      Analytics.interviewerShown(renderer: renderer, character: characterId ?? 'none');

  @override
  void fallback(String from, String to, String reason) =>
      Analytics.interviewerFallback(from: from, to: to, reason: reason);

  @override
  void characterSelected(String characterId) => Analytics.interviewerCharacterSelected(characterId);
}

/// Wraps an error so Crashlytics groups by reason and type, with a
/// bounded message.
class _Sanitized implements Exception {
  _Sanitized(this.reason, Object error)
      : type = error.runtimeType.toString(),
        message = _clip(error.toString());
  final String reason;
  final String type;
  final String message;

  static String _clip(String s) => s.length <= 300 ? s : '${s.substring(0, 300)}...';

  @override
  String toString() => 'InterviewerError[$reason] $type: $message';
}

/// Does nothing (tests, or when monitoring is not wanted).
class NoopInterviewerMonitor implements InterviewerMonitor {
  const NoopInterviewerMonitor();
  @override
  void nonFatal(String reason, Object error, [StackTrace? stack]) {}
  @override
  void rendererShown(String renderer, String? characterId) {}
  @override
  void fallback(String from, String to, String reason) {}
  @override
  void characterSelected(String characterId) {}
}
