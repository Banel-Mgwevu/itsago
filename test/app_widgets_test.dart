import 'package:flutter/semantics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/app_theme.dart';

Widget _host(Widget child, {double scale = 1}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(360, 740), textScaler: TextScaler.linear(scale)),
        child: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  testWidgets('back button: 48 dp tap area, labelled, custom handler', (t) async {
    var taps = 0;
    final h = t.ensureSemantics();
    await t.pumpWidget(_host(Builder(
        builder: (c) => AppWidgets.backButton(c, onTap: () => taps++))));
    final box = t.getSize(find.byType(GestureDetector).first);
    expect(box.width, greaterThanOrEqualTo(AppSizes.minTap));
    expect(box.height, greaterThanOrEqualTo(AppSizes.minTap));
    // A tap near the edge (outside the 38 dp visual) still counts.
    final r = t.getRect(find.byType(GestureDetector).first);
    await t.tapAt(r.topLeft + const Offset(2, 2));
    expect(taps, 1);
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    final node = t.getSemantics(find.bySemanticsLabel('Back'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    h.dispose();
  });

  testWidgets('primary button does not overflow at 2x text on 360 dp', (t) async {
    await t.pumpWidget(_host(Padding(
        padding: const EdgeInsets.all(16),
        child: AppWidgets.primaryButton(
            label: 'CONTINUE WITH STANDARD QUESTIONS', icon: Icons.arrow_forward, onTap: () {})),
        scale: 2));
    expect(t.takeException(), isNull);
  });

  testWidgets('AI disclaimer: readable text, no overflow at 2x on 360 dp', (t) async {
    await t.pumpWidget(_host(Padding(padding: const EdgeInsets.all(16), child: AppWidgets.aiDisclaimer()), scale: 2));
    expect(find.text(AppWidgets.aiDisclaimerText), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
