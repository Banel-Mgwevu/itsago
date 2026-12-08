import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/celebration.dart';
import 'package:interviewai/cv_glow_up_screen.dart';

void main() {
  Widget host(Widget child, {bool reduce = false, double scale = 1}) => MediaQuery(
      data: MediaQueryData(size: const Size(360, 740), disableAnimations: reduce,
          textScaler: TextScaler.linear(scale)),
      child: MaterialApp(home: Builder(builder: (ctx) => Scaffold(body: Center(
          child: ElevatedButton(
              onPressed: () => Navigator.of(ctx).push(MaterialPageRoute(builder: (_) => child)),
              child: const Text('open')))))));

  Future<void> open(WidgetTester t, Widget w, {bool reduce = false, double scale = 1, int waitMs = 400}) async {
    await t.pumpWidget(host(w, reduce: reduce, scale: scale));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(Duration(milliseconds: waitMs)); // route transition
  }

  test('messages by gain', () {
    expect(const CvGlowUpScreen(before: 50, after: 77).message,
        'Your CV is now more likely to get past screening software.');
    expect(const CvGlowUpScreen(before: 50, after: 55).message, 'Nice improvement, every point counts.');
    expect(const CvGlowUpScreen(before: 70, after: 70).message, contains('already in good shape'));
  });

  testWidgets('counts up from before to after, +X label, confetti at 10+', (t) async {
    await open(t, const CvGlowUpScreen(before: 48, after: 75), waitMs: 100);
    expect(find.text('48'), findsWidgets);
    await t.pump(const Duration(milliseconds: 2100));
    expect(find.text('75'), findsOneWidget);
    expect(find.text('+27 points'), findsOneWidget);
    expect(find.byType(ConfettiBurst), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1600));
    expect(find.byType(ConfettiBurst), findsNothing, reason: 'confetti removes itself');
  });

  testWidgets('small gain: no confetti', (t) async {
    await open(t, const CvGlowUpScreen(before: 60, after: 66));
    await t.pump(const Duration(milliseconds: 2000));
    expect(find.text('+6 points'), findsOneWidget);
    expect(find.byType(ConfettiBurst), findsNothing);
  });

  testWidgets('no improvement: no celebration, tips shown', (t) async {
    await open(t, const CvGlowUpScreen(before: 70, after: 68, tips: ['Add numbers to your results']));
    await t.pump(const Duration(milliseconds: 2000));
    expect(find.textContaining('points'), findsNothing);
    expect(find.text('Add numbers to your results'), findsOneWidget);
    expect(find.byType(ConfettiBurst), findsNothing);
  });

  testWidgets('reduce motion: final state at once; View my new CV returns', (t) async {
    await open(t, const CvGlowUpScreen(before: 40, after: 80), reduce: true);
    expect(find.text('80'), findsOneWidget);
    expect(find.text('+40 points'), findsOneWidget);
    expect(find.byType(ConfettiBurst), findsNothing);
    await t.tap(find.text('View my new CV'));
    await t.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('fits 360 dp at 2x text', (t) async {
    await open(t, const CvGlowUpScreen(before: 40, after: 52, tips: ['a', 'b']), scale: 2);
    await t.pump(const Duration(milliseconds: 2000));
    expect(t.takeException(), isNull);
  });
}
