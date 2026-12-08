import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/app_theme.dart';

void main() {
  testWidgets('AI disclaimer: readable text, no overflow at 2x on 360 dp', (t) async {
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(360, 800), textScaler: TextScaler.linear(2)),
      child: MaterialApp(home: Scaffold(body: Padding(
        padding: const EdgeInsets.all(16), child: AppWidgets.aiDisclaimer())))));
    expect(find.text(AppWidgets.aiDisclaimerText), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
