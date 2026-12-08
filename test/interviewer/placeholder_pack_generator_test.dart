// Generates the PLACEHOLDER sprite character pack used by the tests:
// test/fixtures/assets/interviewers/placeholder_kit/
//
//   ITSAGO_WRITE_PACK=1 flutter test test/interviewer/placeholder_pack_generator_test.dart
//
// Simple shapes only - NOT for release. It exists to prove the sprite
// engine end to end (layers, loops, blink frames, all 12 visemes,
// overlays, anchors, a non-default canvas size).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/viseme.dart';

const _dir = 'test/fixtures/assets/interviewers/placeholder_kit';
const _w = 270.0, _h = 338.0;
const _mouth = Size(60, 40), _eyes = Size(100, 30), _smile = Size(140, 40), _nod = Size(120, 30);
const _mouthAt = Offset(135, 160), _eyesAt = Offset(135, 118), _smileAt = Offset(135, 150), _nodAt = Offset(135, 100);
const _pivot = Offset(135, 205);

Future<List<int>> _png(Size s, void Function(Canvas c) draw) async {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec));
  final img = await rec.endRecording().toImage(s.width.round(), s.height.round());
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bytes!.buffer.asUint8List();
}

Paint _p(int c) => Paint()..color = Color(c)..isAntiAlias = true;

Map<String, Future<List<int>> Function()> _images() {
  const full = Size(_w, _h);
  void body(Canvas c, double lift) {
    c.drawPath(
        Path()
          ..moveTo(40, _h)
          ..lineTo(60, 250 + lift)
          ..quadraticBezierTo(135, 222 + lift, 210, 250 + lift)
          ..lineTo(230, _h)
          ..close(),
        _p(0xFF2E4A62));
    c.drawRect(Rect.fromLTWH(118, 200 + lift, 34, 40), _p(0xFFB0835E)); // neck
  }

  return {
    'background.png': () => _png(full, (c) {
          c.drawRect(Offset.zero & full, _p(0xFFE9E2D6));
          c.drawRect(const Rect.fromLTWH(190, 30, 60, 120), _p(0xFFCFC3B2)); // a shelf
        }),
    'body.png': () => _png(full, (c) => body(c, 0)),
    'idle_0.png': () => _png(full, (c) => body(c, 0)),
    'idle_1.png': () => _png(full, (c) => body(c, -2)),
    'listen_0.png': () => _png(full, (c) {
          body(c, 0);
          c.drawCircle(const Offset(200, 300), 6, _p(0xFFD3A64F)); // a lapel pin marks the loop
        }),
    'listen_1.png': () => _png(full, (c) {
          body(c, -1);
          c.drawCircle(const Offset(200, 299), 6, _p(0xFFD3A64F));
        }),
    'head.png': () => _png(full, (c) {
          c.drawOval(Rect.fromCenter(center: const Offset(135, 130), width: 120, height: 150), _p(0xFFB0835E));
          c.drawArc(Rect.fromCenter(center: const Offset(135, 112), width: 130, height: 120), math.pi, math.pi, true,
              _p(0xFF1C1411)); // hair
        }),
    'eyes_open.png': () => _png(_eyes, (c) {
          for (final x in [28.0, 72.0]) {
            c.drawOval(Rect.fromCenter(center: Offset(x, 15), width: 26, height: 14), _p(0xFFFFFFFF));
            c.drawCircle(Offset(x, 15), 5, _p(0xFF3A2416));
          }
        }),
    'eyes_half.png': () => _png(_eyes, (c) {
          for (final x in [28.0, 72.0]) {
            c.drawOval(Rect.fromCenter(center: Offset(x, 16), width: 26, height: 6), _p(0xFFFFFFFF));
          }
        }),
    'eyes_closed.png': () => _png(_eyes, (c) {
          for (final x in [28.0, 72.0]) {
            c.drawRect(Rect.fromCenter(center: Offset(x, 16), width: 26, height: 3), _p(0xFF5E3A28));
          }
        }),
    for (final v in Viseme.values)
      'mouth_${v.key.toLowerCase()}.png': () => _png(_mouth, (c) {
            final t = MouthPose.targets[v]!;
            final w = 24 + t.width * 18 + 10;
            final h = 3 + t.open * 26;
            c.drawOval(Rect.fromCenter(center: const Offset(30, 20), width: w, height: h), _p(0xFF5E2D27));
            if (t.teeth > 0.3) c.drawRect(Rect.fromLTWH(30 - w / 3, 20 - h / 2, w * 2 / 3, 4), _p(0xFFF4EFE8));
          }),
    'smile.png': () => _png(_smile, (c) {
          for (final x in [22.0, 118.0]) {
            c.drawCircle(Offset(x, 20), 12, _p(0x66C0604E));
          }
        }),
    'nod.png': () => _png(_nod, (c) {
          c.drawOval(const Rect.fromLTWH(10, 8, 100, 16), _p(0x33000000));
        }),
  };
}

Map<String, Object> manifest() => {
      'schemaVersion': 1,
      'id': 'placeholder_kit',
      'name': 'Placeholder',
      'version': '0.1.0',
      'placeholder': true,
      'canvas': {'width': _w, 'height': _h},
      'license': {
        'type': 'original',
        'holder': 'ITSAGO',
        'notes': 'Generated test art. Not for release.',
      },
      'layers': {'background': 'background.png', 'body': 'body.png', 'head': 'head.png'},
      'anchors': {
        'headPivot': [_pivot.dx, _pivot.dy]
      },
      'mouth': {
        'anchor': [_mouthAt.dx, _mouthAt.dy],
        'size': [_mouth.width, _mouth.height],
        'visemes': {for (final v in Viseme.values) v.key: 'mouth_${v.key.toLowerCase()}.png'},
      },
      'eyes': {
        'anchor': [_eyesAt.dx, _eyesAt.dy],
        'size': [_eyes.width, _eyes.height],
        'open': 'eyes_open.png',
        'blink': ['eyes_half.png', 'eyes_closed.png'],
      },
      'overlays': {
        'smile': {
          'image': 'smile.png',
          'anchor': [_smileAt.dx, _smileAt.dy],
          'size': [_smile.width, _smile.height]
        },
        'nod': {
          'image': 'nod.png',
          'anchor': [_nodAt.dx, _nodAt.dy],
          'size': [_nod.width, _nod.height]
        },
      },
      'loops': {
        'idle': {
          'fps': 2,
          'frames': ['idle_0.png', 'idle_1.png']
        },
        'listening': {
          'fps': 2,
          'frames': ['listen_0.png', 'listen_1.png']
        },
      },
      'motion': {'yawPx': 4, 'pitchPx': 4, 'breathPx': 1, 'gazePx': 2},
    };

void main() {
  testWidgets('write placeholder character pack', (tester) async {
    await tester.runAsync(() async {
      Directory(_dir).createSync(recursive: true);
      for (final e in _images().entries) {
        File('$_dir/${e.key}').writeAsBytesSync(await e.value());
      }
      File('$_dir/character.json').writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(manifest())}\n');
    });
  }, skip: Platform.environment['ITSAGO_WRITE_PACK'] != '1');
}
