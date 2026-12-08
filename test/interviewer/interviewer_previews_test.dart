// Writes PNG previews of every interviewer state and style to
// docs/interviewer-previews/ for visual review. Skipped unless
// ITSAGO_WRITE_PREVIEWS=1:
//
//   ITSAGO_WRITE_PREVIEWS=1 flutter test test/interviewer/interviewer_previews_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/interviewer_controller.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';

import 'preview_harness.dart';

final bool _write = Platform.environment['ITSAGO_WRITE_PREVIEWS'] == '1';

Future<void> _shoot(WidgetTester tester, InterviewerController c, String file) async {
  final key = GlobalKey();
  await tester.binding.setSurfaceSize(const Size(540, 675));
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    home: RepaintBoundary(
      key: key,
      child: SizedBox(width: 540, height: 675, child: Builder(builder: (ctx) => c.renderer.build(ctx, c.pose, c.frame))),
    ),
  ));
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final out = File('docs/interviewer-previews/$file.png');
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  c.dispose();
}

void main() {
  setUp(() {});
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
  for (final (file, state, style) in cases) {
    testWidgets('preview $file', (tester) async {
      await tester.pumpWidget(Container());
      final c = await PreviewHarness.posed(state, style: style);
      await _shoot(tester, c, file);
    }, skip: !_write);
  }
}
