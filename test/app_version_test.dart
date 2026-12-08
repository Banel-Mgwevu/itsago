import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/app_version.dart';
import 'package:interviewai/legal_versions.dart';

void main() {
  test('kAppVersion matches pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final name = line.split(':')[1].trim().split('+').first;
    expect(kAppVersion, name);
  });

  test('Terms label carries the Terms version', () {
    expect(LegalVersions.termsLabel, contains('v${LegalVersions.terms}'));
  });
}
