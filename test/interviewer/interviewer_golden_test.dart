// Golden snapshots of every interviewer state and style (vector Lizzy).
// Deterministic: fixed seed (42), fake clock, no text in the art.
//
// Update after an intentional art change:
//   flutter test --update-goldens test/interviewer/interviewer_golden_test.dart
//
// Goldens are rendered by the test engine on the developer machine
// (Windows). Anti-aliasing can differ slightly on other platforms, so run
// the golden check on the same OS that generated them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';

import 'preview_harness.dart';

void main() {
  final cases = <(String, String, InterviewerStyle)>[
    ('idle', 'idle', InterviewerStyle.friendly),
    ('speaking', 'speaking', InterviewerStyle.friendly),
    ('listening', 'listening', InterviewerStyle.friendly),
    ('thinking', 'thinking', InterviewerStyle.friendly),
    ('goodbye', 'goodbye', InterviewerStyle.friendly),
    ('style_friendly', 'listening', InterviewerStyle.friendly),
    ('style_neutral', 'listening', InterviewerStyle.neutral),
    ('style_pressure', 'listening', InterviewerStyle.pressure),
  ];

  for (final (name, state, style) in cases) {
    testWidgets('golden $name', (tester) async {
      await tester.binding.setSurfaceSize(const Size(270, 338));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = await PreviewHarness.posed(state, style: style);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          child: SizedBox(
              width: 270, height: 338, child: Builder(builder: (ctx) => c.renderer.build(ctx, c.pose, c.frame))),
        ),
      ));
      await tester.pump();
      await expectLater(find.byType(RepaintBoundary).first, matchesGoldenFile('goldens/$name.png'));
      c.dispose();
    });
  }
}
