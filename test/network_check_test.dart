import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/network_check.dart';

void main() {
  final original = NetworkCheck.lookup;
  tearDown(() => NetworkCheck.lookup = original);

  test('online when the host resolves', () async {
    NetworkCheck.lookup = (_) async => [InternetAddress('142.250.1.1')];
    expect(await NetworkCheck.isOnline(), isTrue);
  });

  test('offline on a socket error', () async {
    NetworkCheck.lookup = (_) async => throw const SocketException('no network');
    expect(await NetworkCheck.isOnline(), isFalse);
  });

  test('offline when the lookup hangs', () async {
    NetworkCheck.lookup = (_) => Completer<List<InternetAddress>>().future;
    expect(await NetworkCheck.isOnline(timeout: const Duration(milliseconds: 20)), isFalse);
  });

  test('unknown errors do not claim offline', () async {
    NetworkCheck.lookup = (_) async => throw StateError('weird');
    expect(await NetworkCheck.isOnline(), isTrue);
  });
}
