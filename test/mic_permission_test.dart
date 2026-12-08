import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/mic_permission.dart';

void main() {
  late bool? result;
  Widget host() => MaterialApp(home: Builder(builder: (ctx) => Scaffold(body: Center(
      child: TextButton(
          onPressed: () async => result = await MicPermission.ensure(ctx),
          child: const Text('start'))))));

  setUp(() => result = null);
  tearDown(() => MicPermission.check = () async => true);

  testWidgets('allowed: no dialog, interview may start', (t) async {
    MicPermission.check = () async => true;
    await t.pumpWidget(host());
    await t.tap(find.text('start'));
    await t.pumpAndSettle();
    expect(result, isTrue);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('denied: friendly dialog with Open Settings, interview does not start', (t) async {
    MicPermission.check = () async => false;
    await t.pumpWidget(host());
    await t.tap(find.text('start'));
    await t.pumpAndSettle();
    expect(find.text('Turn on your microphone'), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);
    await t.tap(find.text('Not now'));
    await t.pumpAndSettle();
    expect(result, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
