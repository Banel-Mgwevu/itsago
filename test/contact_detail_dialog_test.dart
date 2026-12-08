import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/ats_cv_builder_screen.dart';

void main() {
  group('validate', () {
    String? v(String s, bool email) => ContactDetailDialog.validate(s, isEmail: email);
    test('email', () {
      expect(v('', true), isNotNull);
      expect(v('thandi', true), isNotNull);
      expect(v('thandi@mail', true), isNotNull);
      expect(v(' thandi@mail.co.za ', true), isNull);
    });
    test('phone', () {
      expect(v('', false), isNotNull);
      expect(v('12345', false), isNotNull);
      expect(v('call me', false), isNotNull);
      expect(v('071 234 5678', false), isNull);
      expect(v('+27 71 234 5678', false), isNull);
      expect(v('(011) 555-1234', false), isNull);
    });
  });

  testWidgets('shows an inline error, then returns the trimmed value', (t) async {
    String? result = 'unset';
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(
      onPressed: () async => result = await showDialog<String>(context: c,
          builder: (_) => const ContactDetailDialog(message: 'Need a phone', isEmail: false)),
      child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('ADD & CONTINUE'));
    await t.pump();
    expect(find.text('Enter your phone number'), findsOneWidget);
    await t.enterText(find.byType(TextField), ' 071 234 5678 ');
    await t.pump();
    expect(find.text('Enter your phone number'), findsNothing);
    await t.tap(find.text('ADD & CONTINUE'));
    await t.pumpAndSettle();
    expect(result, '071 234 5678');
  });

  testWidgets('no overflow at 2x text on a 360 dp phone', (t) async {
    t.view.physicalSize = const Size(360, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: MediaQuery(
      data: MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(2)),
      child: Scaffold(body: ContactDetailDialog(
          message: 'Your CV is missing a phone number. Add it so employers can reach you easily.',
          isEmail: false)))));
    expect(t.takeException(), isNull);
  });
}
