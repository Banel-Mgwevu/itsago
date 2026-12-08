import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/celebration.dart';

void main() {
  group('InterviewCelebration', () {
    test('tiers follow the results screen bands', () {
      expect(InterviewCelebration.from(score: 80).tier, CelebrationTier.strong);
      expect(InterviewCelebration.from(score: 75).tier, CelebrationTier.strong);
      expect(InterviewCelebration.from(score: 60).tier, CelebrationTier.good);
      expect(InterviewCelebration.from(score: 54.9).tier, CelebrationTier.needsWork);
    });

    test('confetti only for strong and good; headlines as specified', () {
      final s = InterviewCelebration.from(score: 90);
      final g = InterviewCelebration.from(score: 60);
      final n = InterviewCelebration.from(score: 30);
      expect([s.confetti, g.confetti, n.confetti], [true, true, false]);
      expect(s.headline, 'Yoh, you nailed it! 🎉');
      expect(g.headline, "Great job, you're getting sharper!");
      expect(n.headline, 'Well done for finishing! Every practice gets you closer.');
    });

    test('personal best only beats a real previous best', () {
      expect(InterviewCelebration.from(score: 70, previousCount: 4, previousBest: 65).personalBest, isTrue);
      expect(InterviewCelebration.from(score: 65.2, previousCount: 4, previousBest: 64.9).personalBest, isFalse,
          reason: 'same rounded score is not a new best');
      expect(InterviewCelebration.from(score: 70, previousCount: 0).personalBest, isFalse, reason: 'first ever');
      expect(InterviewCelebration.from(score: 70).personalBest, isFalse, reason: 'history unknown');
    });

    test('progress line from the 3rd interview', () {
      expect(InterviewCelebration.from(score: 70, previousCount: 1).progressLine, isNull);
      expect(InterviewCelebration.from(score: 70, previousCount: 4).progressLine,
          "That's your 5th practice interview 💪");
      expect(InterviewCelebration.from(score: 70).progressLine, isNull);
    });

    test('ordinal', () {
      expect([1, 2, 3, 4, 11, 12, 13, 21, 22, 23, 101, 112].map(ordinal).toList(),
          ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '23rd', '101st', '112th']);
    });
  });

  Widget host(Widget child, {bool reduce = false}) => MediaQuery(
        data: MediaQueryData(size: const Size(360, 740), disableAnimations: reduce,
            textScaler: const TextScaler.linear(2)),
        child: MaterialApp(home: Scaffold(body: child)));

  testWidgets('confetti finishes in 1.5 s and calls onDone', (t) async {
    var done = false;
    await t.pumpWidget(host(Stack(children: [
      Positioned.fill(child: ConfettiBurst(seed: 1, onDone: () => done = true)),
    ])));
    expect(find.byType(CustomPaint), findsWidgets);
    await t.pump(const Duration(milliseconds: 1400));
    expect(done, isFalse);
    await t.pump(const Duration(milliseconds: 150));
    expect(done, isTrue);
  });

  testWidgets('reduce motion: no confetti drawn, banner shown still', (t) async {
    await t.pumpWidget(host(Column(children: [
      CelebrationBanner(celebration: InterviewCelebration.from(score: 90, previousCount: 4, previousBest: 60)),
      const SizedBox(height: 100, child: ConfettiBurst(seed: 1)),
    ]), reduce: true));
    expect(find.descendant(of: find.byType(ConfettiBurst), matching: find.byType(CustomPaint)), findsNothing);
    expect(find.text('New personal best!'), findsOneWidget);
    expect(find.text("That's your 5th practice interview 💪"), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('banner fits 360 dp at 2x text for every tier', (t) async {
    for (final s in [90.0, 60.0, 20.0]) {
      await t.pumpWidget(host(SingleChildScrollView(child: CelebrationBanner(
          celebration: InterviewCelebration.from(score: s, previousCount: 9, previousBest: 10)))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
  });
}
