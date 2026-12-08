import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/consent_service.dart';
import 'package:interviewai/legal_versions.dart';
import 'package:interviewai/terms_update_sheet.dart';

void main() {
  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('I AGREE needs the age box; failure shows an error and keeps the sheet', (t) async {
    var calls = 0;
    var result = false;
    await t.pumpWidget(host(TermsUpdateSheet(onAgree: () async { calls++; return result; })));
    expect(find.text("We've updated our Terms"), findsOneWidget);
    expect(find.text(LegalVersions.termsLabel), findsOneWidget);

    await t.tap(find.text('I AGREE'));
    await t.pump();
    expect(calls, 0, reason: 'disabled until the age box is ticked');

    await t.tap(find.byType(CheckboxListTile));
    await t.pump();
    await t.tap(find.text('I AGREE'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.textContaining("Couldn't save that"), findsOneWidget);
  });

  test('consent record has the agreed fields and current versions', () {
    final c = ConsentService.record(platform: 'android')['consents'] as Map;
    expect(c.keys.toSet(), {'termsVersion', 'privacyVersion', 'aiConsentVersion', 'acceptedAt', 'appVersion', 'platform'});
    expect(c['termsVersion'], LegalVersions.terms);
    expect(c['platform'], 'android');
  });
}
