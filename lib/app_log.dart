import 'package:flutter/foundation.dart';

/// Debug-only logging. Prints nothing in release builds, so personal data
/// (interview transcripts, emails, tokens) never reaches device logs.
/// Use this instead of print().
void appLog(Object? message) {
  if (kDebugMode) debugPrint('$message');
}
