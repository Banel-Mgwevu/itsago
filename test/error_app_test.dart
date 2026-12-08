import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/main.dart';

void main() {
  testWidgets('startup error screen is friendly and retries', (tester) async {
    var retried = 0;
    await tester.pumpWidget(ErrorApp(message: 'FirebaseException: boom', onRetry: () => retried++));
    expect(find.text('Eish, ITSAGO couldn\'t start'), findsOneWidget);
    expect(find.textContaining('Check your internet connection'), findsOneWidget);
    await tester.tap(find.text('TRY AGAIN'));
    expect(retried, 1);
  });

  testWidgets('no overflow on a small phone at large text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(320, 568), textScaler: TextScaler.linear(2)),
      child: ErrorApp(message: 'x', onRetry: () {}),
    ));
    expect(tester.takeException(), isNull);
  });
}
