import 'dart:async';
import 'dart:io';

/// A quick "are we online?" check (no extra package): a DNS lookup of the
/// Firebase host with a short timeout. Used to show a friendly offline
/// message instead of a long wait or a raw error.
///
/// It can be wrong on unusual networks, so callers always offer
/// "Try again" and never hard-block on it alone.
class NetworkCheck {
  NetworkCheck._();

  /// Replaceable in tests.
  static Future<List<InternetAddress>> Function(String host) lookup = InternetAddress.lookup;

  static Future<bool> isOnline({Duration timeout = const Duration(seconds: 3)}) async {
    try {
      final r = await lookup('firestore.googleapis.com').timeout(timeout);
      return r.isNotEmpty && r.first.rawAddress.isNotEmpty;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    } catch (_) {
      return true; // unknown problem: don't claim offline
    }
  }
}
