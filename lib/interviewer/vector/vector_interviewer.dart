import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../interviewer_pose.dart';
import '../interviewer_renderer.dart';
import 'vector_character.dart';

/// The interviewer drawn with Flutter vector graphics (CustomPainter).
///
/// Everything is drawn in a fixed 1080 x 1350 design space and scaled to
/// the tile. Static parts (office, body, hair) are recorded once into
/// pictures; only the face features are rebuilt each frame, reusing Path
/// and Paint objects. Gradients are created once and positioned with
/// canvas transforms, so frames allocate almost nothing.
class VectorInterviewer extends InterviewerRenderer {
  VectorInterviewer(this.character);

  final VectorCharacter character;

  static const double designWidth = 1080;
  static const double designHeight = 1350;

  _VectorArt? _art;
  bool _disposed = false;
  bool _reported = false;

  @override
  String get kind => 'vector';

  @override
  String? get characterId => character.id;

  @override
  String? get characterName => character.name;

  bool get isReady => _art != null;

  @override
  Future<void> initialize() async {
    if (_disposed) throw InterviewerRendererException('renderer already disposed');
    if (_art != null) return;
    try {
      _art = _VectorArt(character);
    } catch (e) {
      _art?.dispose();
      _art = null;
      throw InterviewerRendererException('could not build vector art', cause: e);
    }
  }

  @override
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame) => Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: CustomPaint(painter: _BackgroundPainter(this))),
          RepaintBoundary(child: CustomPaint(painter: _FigurePainter(this, pose, frame))),
        ],
      );

  @override
  void dispose() {
    _disposed = true;
    _art?.dispose();
    _art = null;
  }

  /// Scale and offset that place the design space in [size] (cover, with
  /// any vertical crop taken mostly from the bottom so the face stays).
  static (double, double, double) fit(Size size) {
    final s = math.max(size.width / designWidth, size.height / designHeight);
    final dx = (size.width - designWidth * s) / 2;
    final dy = (size.height - designHeight * s) * 0.3;
    return (s, dx, dy);
  }

  void _paintSafely(Canvas canvas, Size size, void Function(_VectorArt art) paint) {
    final art = _art;
    if (art == null || size.isEmpty) return;
    final (s, dx, dy) = fit(size);
    canvas.save();
    try {
      canvas.clipRect(Offset.zero & size);
      canvas.translate(dx, dy);
      canvas.scale(s);
      paint(art);
    } catch (e, st) {
      if (!_reported) {
        _reported = true;
        // Not during paint: listeners may rebuild the screen.
        scheduleMicrotask(() => onFailure?.call(e, st));
      }
    } finally {
      canvas.restore();
    }
  }
}

class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.r);
  final VectorInterviewer r;
  @override
  void paint(Canvas canvas, Size size) => r._paintSafely(canvas, size, (a) => a.paintBackground(canvas));
  @override
  bool shouldRepaint(_BackgroundPainter old) => old.r != r;
}

class _FigurePainter extends CustomPainter {
  _FigurePainter(this.r, this.pose, Listenable frame) : super(repaint: frame);
  final VectorInterviewer r;
  final InterviewerPose pose;
  @override
  void paint(Canvas canvas, Size size) => r._paintSafely(canvas, size, (a) => a.paintFigure(canvas, pose));
  @override
  bool shouldRepaint(_FigurePainter old) => old.r != r || old.pose != pose;
}

double _lerp(double a, double b, double t) => a + (b - a) * t;
double _smooth(double e0, double e1, double x) {
  final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

Color _a(Color c, double opacity) => c.withValues(alpha: (c.a * opacity).clamp(0.0, 1.0));

/// Pre-built pictures, shaders and reusable paths for one character.
class _VectorArt {
  _VectorArt(this.c)
      : fw = c.faceWidth,
        cx = 540 {
    _buildShaders();
    background = _record(_drawBackground);
    body = _record(_drawBody);
    hairBack = _record(_drawHairBack);
    hairFront = _record(_drawHairFront);
  }

  final VectorCharacter c;
  final double fw;
  final double cx;

  late final ui.Picture background, body, hairBack, hairFront;

  // Reused every frame.
  final Path _face = Path();
  final Path _p = Path();
  final Path _q = Path();
  final Paint _fill = Paint()..isAntiAlias = true;
  final Paint _stroke = Paint()
    ..isAntiAlias = true
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  // Shaders (created once, positioned with canvas transforms).
  late final Paint _faceLight, _faceShade, _jawShade, _irisPaint, _lidShadow, _blushPaint, _neckPaint, _handPaint;

  static const double eyeY = 468;
  static const double headTop = 262;

  ui.Picture _record(void Function(Canvas) draw) {
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    draw(canvas);
    return rec.endRecording();
  }

  void dispose() {
    background.dispose();
    body.dispose();
    hairBack.dispose();
    hairFront.dispose();
  }

  void _buildShaders() {
    _faceLight = Paint()
      ..shader = ui.Gradient.radial(
        Offset(cx - 45, 430), 330,
        [c.skinHighlight, c.skin, Color.lerp(c.skin, c.skinShadow, 0.55)!],
        [0.0, 0.55, 1.0],
      );
    _faceShade = Paint()
      ..shader = ui.Gradient.linear(
        Offset(cx + 40, 0), Offset(cx + 175 * fw, 0),
        [_a(c.skinShadow, 0), _a(c.skinShadow, 0.55)],
      );
    _jawShade = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 590), const Offset(0, 722),
        [_a(c.skinShadow, 0), _a(c.skinShadow, 0.42)],
      );
    _irisPaint = Paint()
      ..shader = ui.Gradient.radial(
        Offset.zero, 17,
        [Color.lerp(c.iris, const Color(0xFFB07A4A), 0.45)!, c.iris, Color.lerp(c.iris, const Color(0xFF000000), 0.6)!],
        [0.0, 0.7, 1.0],
      );
    _lidShadow = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, -26), const Offset(0, -4),
        [const Color(0x66301810), const Color(0x00301810)],
      );
    _blushPaint = Paint()
      ..shader = ui.Gradient.radial(Offset.zero, 50, [c.blush, _a(c.blush, 0)]);
    _neckPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(cx - 60, 0), Offset(cx + 60, 0),
        [c.skin, Color.lerp(c.skin, c.skinShadow, 0.7)!],
      );
    _handPaint = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(-40, 0), const Offset(40, 0),
        [c.skinHighlight, c.skin],
      );
  }

  // ── Background: a softly lit modern office ───────────────────────────
  void paintBackground(Canvas canvas) => canvas.drawPicture(background);

  void _drawBackground(Canvas k) {
    final wall = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 0), const Offset(0, 1350),
        [Color.lerp(c.wall, const Color(0xFFFFFFFF), 0.25)!, c.wall, c.wallShade],
        [0.0, 0.5, 1.0],
      );
    k.drawRect(const Rect.fromLTRB(-1400, -600, 2480, 1950), wall);

    // Window on the left (the key light comes from here).
    const win = Rect.fromLTRB(-260, 110, 300, 1010);
    k.drawRect(win.inflate(18), Paint()..color = Color.lerp(c.wallShade, const Color(0xFFFFFFFF), 0.35)!);
    k.drawRect(
      win,
      Paint()
        ..shader = ui.Gradient.linear(
          win.topLeft, win.bottomRight,
          const [Color(0xFFFBF8F1), Color(0xFFE6EEEF), Color(0xFFDDE7E2)],
          [0.0, 0.6, 1.0],
        ),
    );
    // Soft greenery outside, low contrast for depth.
    final leaf = Paint()..color = const Color(0x2E6E8F6A);
    for (final o in const [Offset(-150, 860), Offset(-40, 920), Offset(80, 880), Offset(200, 940), Offset(-210, 760)]) {
      k.drawOval(Rect.fromCenter(center: o, width: 230, height: 150), leaf);
    }
    final mullion = Paint()..color = Color.lerp(c.wallShade, const Color(0xFFFFFFFF), 0.5)!;
    k.drawRect(const Rect.fromLTRB(14, 110, 30, 1010), mullion);
    k.drawRect(const Rect.fromLTRB(-260, 540, 300, 554), mullion);
    // Daylight spilling onto the wall.
    k.drawRect(
      const Rect.fromLTRB(-260, -200, 1400, 1500),
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(260, 420), 720,
          const [Color(0x40FFFDF5), Color(0x00FFFDF5)],
        ),
    );

    // Bookshelf on the right, softened so it sits back.
    const shelf = Rect.fromLTRB(770, 200, 1500, 1120);
    k.drawRect(shelf, Paint()..color = Color.lerp(c.wallShade, const Color(0xFF8B6E55), 0.35)!);
    final board = Paint()..color = Color.lerp(c.wallShade, const Color(0xFFA88C70), 0.6)!;
    final rnd = math.Random(11);
    const bookColors = [Color(0xFF8D9DAA), Color(0xFFC4A57E), Color(0xFF9E6E5E), Color(0xFF73836C), Color(0xFFD9CCB6), Color(0xFF5E6E80)];
    for (final y in const [420.0, 650.0, 880.0, 1110.0]) {
      var x = 790.0;
      while (x < 1480) {
        final w = 22.0 + rnd.nextDouble() * 26;
        final h = 120.0 + rnd.nextDouble() * 70;
        final lean = rnd.nextDouble() < 0.08;
        final col = Color.lerp(bookColors[rnd.nextInt(bookColors.length)], c.wall, 0.45)!;
        if (lean) {
          k.save();
          k.translate(x, y);
          k.rotate(-0.18);
          k.drawRect(Rect.fromLTWH(0, -h, w, h), Paint()..color = col);
          k.restore();
          x += w + 18;
        } else {
          k.drawRect(Rect.fromLTWH(x, y - h, w, h), Paint()..color = col);
          x += w + 2;
        }
        if (rnd.nextDouble() < 0.07) x += 60; // gap
      }
      k.drawRect(Rect.fromLTRB(shelf.left, y, shelf.right, y + 16), board);
    }
    // Small plant on a shelf.
    final pot = Paint()..color = Color.lerp(const Color(0xFFB9785A), c.wall, 0.35)!;
    k.drawRect(const Rect.fromLTRB(1010, 590, 1080, 650), pot);
    final shelfLeaf = Paint()..color = Color.lerp(const Color(0xFF4F6E48), c.wall, 0.4)!;
    for (var i = 0; i < 7; i++) {
      k.save();
      k.translate(1045, 595);
      k.rotate(-1.2 + i * 0.4);
      k.drawOval(const Rect.fromLTWH(-9, -80, 18, 80), shelfLeaf);
      k.restore();
    }

    // Tall plant behind her, lower left.
    final big = Paint()..color = Color.lerp(const Color(0xFF3F5E3E), c.wall, 0.3)!;
    final stem = Paint()
      ..color = Color.lerp(const Color(0xFF3F5E3E), c.wall, 0.4)!
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    for (var i = 0; i < 9; i++) {
      final ang = -2.3 + i * 0.32;
      final len = 260.0 + (i % 3) * 70;
      final base = const Offset(150, 1350);
      final tip = base + Offset(math.cos(ang), math.sin(ang)) * len;
      k.drawLine(base, tip, stem);
      k.save();
      k.translate(tip.dx, tip.dy);
      k.rotate(ang + math.pi / 2);
      k.drawOval(const Rect.fromLTWH(-48, -70, 96, 130), big);
      k.restore();
    }

    // Gentle vignette.
    k.drawRect(
      const Rect.fromLTRB(-1400, -600, 2480, 1950),
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(540, 560), 1000,
          const [Color(0x00000000), Color(0x00000000), Color(0x38000000)],
          [0.0, 0.55, 1.0],
        ),
    );
  }

  // ── Body: neck, blazer, blouse, necklace ─────────────────────────────
  void _drawBody(Canvas k) {
    // Neck
    final neck = Path()
      ..moveTo(cx - 64, 610)
      ..cubicTo(cx - 60, 700, cx - 64, 760, cx - 86, 850)
      ..lineTo(cx + 86, 850)
      ..cubicTo(cx + 64, 760, cx + 60, 700, cx + 64, 610)
      ..close();
    k.drawPath(neck, _neckPaint);
    k.save();
    k.clipPath(neck);
    k.drawOval(Rect.fromCenter(center: Offset(cx, 700), width: 190, height: 96),
        Paint()..color = _a(c.skinShadow, 0.55));
    k.restore();

    // Clothing sits a little higher (shorter neck).
    k.save();
    k.translate(0, -28);

    // Blazer
    final torso = Path()
      ..moveTo(212, 1400)
      ..lineTo(220, 1110)
      ..cubicTo(224, 1030, 238, 988, 292, 964)
      ..cubicTo(372, 930, 446, 890, cx - 70, 838)
      ..quadraticBezierTo(cx, 884, cx + 70, 838)
      ..cubicTo(634, 890, 708, 930, 788, 964)
      ..cubicTo(842, 988, 856, 1030, 860, 1110)
      ..lineTo(868, 1400)
      ..close();
    k.drawPath(
      torso,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(150, 0), const Offset(950, 0),
          [Color.lerp(c.blazer, const Color(0xFFFFFFFF), 0.12)!, c.blazer, c.blazerShadow],
          [0.0, 0.45, 1.0],
        ),
    );
    // Shoulder seams and fabric folds.
    final seam = Paint()
      ..color = _a(c.blazerShadow, 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    k.drawPath(Path()..moveTo(300, 1040)..quadraticBezierTo(306, 1200, 300, 1400), seam);
    k.drawPath(Path()..moveTo(780, 1040)..quadraticBezierTo(774, 1200, 780, 1400), seam);

    // Blouse
    final blouse = Path()
      ..moveTo(cx - 100, 846)
      ..lineTo(cx, 1118)
      ..lineTo(cx + 100, 846)
      ..close();
    k.drawPath(
      blouse,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(cx - 100, 0), Offset(cx + 100, 0),
          [c.blouse, Color.lerp(c.blouse, c.blazerShadow, 0.18)!],
        ),
    );
    // Open neckline (skin)
    final vneck = Path()
      ..moveTo(cx - 62, 838)
      ..lineTo(cx, 972)
      ..lineTo(cx + 62, 838)
      ..close();
    k.drawPath(vneck, _neckPaint);
    // Collarbone hints
    final bone = Paint()
      ..color = _a(c.skinShadow, 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    k.drawPath(Path()..moveTo(cx - 46, 860)..quadraticBezierTo(cx - 24, 870, cx - 8, 868), bone);
    k.drawPath(Path()..moveTo(cx + 46, 860)..quadraticBezierTo(cx + 24, 870, cx + 8, 868), bone);
    // Blouse collar edge
    final collar = Paint()
      ..color = Color.lerp(c.blouse, c.blazerShadow, 0.08)!
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeJoin = StrokeJoin.round;
    k.drawPath(Path()..moveTo(cx - 66, 836)..lineTo(cx, 976)..lineTo(cx + 66, 836), collar);

    // Necklace
    k.drawPath(
      Path()
        ..moveTo(cx - 52, 846)
        ..quadraticBezierTo(cx, 960, cx + 52, 846),
      Paint()
        ..color = c.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
    k.drawCircle(Offset(cx, 905), 7, Paint()..color = c.accent);
    k.drawCircle(Offset(cx - 2, 903), 2.4, Paint()..color = const Color(0xCCFFFFFF));

    // Lapels
    for (final s in const [-1.0, 1.0]) {
      final lapel = Path()
        ..moveTo(cx + s * 112, 850)
        ..lineTo(cx + s * 70, 842)
        ..lineTo(cx + s * 6, 1100)
        ..lineTo(cx + s * 20, 1135)
        ..lineTo(cx + s * 62, 980)
        ..lineTo(cx + s * 130, 945)
        ..lineTo(cx + s * 104, 912)
        ..close();
      k.drawPath(lapel, Paint()..color = s < 0 ? Color.lerp(c.blazer, const Color(0xFFFFFFFF), 0.08)! : c.blazer);
      k.drawPath(
        Path()
          ..moveTo(cx + s * 70, 842)
          ..lineTo(cx + s * 6, 1100),
        Paint()
          ..color = _a(const Color(0xFFFFFFFF), 0.16)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      k.drawPath(
        Path()
          ..moveTo(cx + s * 130, 945)
          ..lineTo(cx + s * 62, 980)
          ..lineTo(cx + s * 20, 1135),
        Paint()
          ..color = _a(c.blazerShadow, 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    // Button
    k.drawCircle(Offset(cx + 8, 1190), 11, Paint()..color = c.blazerShadow);
    k.drawCircle(Offset(cx + 6, 1188), 4, Paint()..color = _a(const Color(0xFFFFFFFF), 0.18));
    k.restore();
  }

  // ── Hair ──────────────────────────────────────────────────────────────
  void _drawHairBack(Canvas k) {
    final hair = Paint()..color = c.hair;
    if (c.hairStyle == VectorHairStyle.bun) {
      k.drawOval(Rect.fromCenter(center: Offset(cx, 400), width: 380 * fw, height: 420), hair);
      k.drawCircle(Offset(cx, 182), 84, hair);
      _texture(k, Rect.fromCenter(center: Offset(cx, 182), width: 160, height: 160), 70, 7, 11, circle: true);
      return;
    }
    final mass = Rect.fromCenter(center: Offset(cx, 362), width: 480 * fw, height: 446);
    k.drawOval(mass, hair);
    k.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(cx - 214 * fw, 360, cx + 214 * fw, 570), const Radius.circular(90)),
      hair,
    );
    // Break up the silhouette with curl clusters so it is not a perfect oval.
    final rim = math.Random(5);
    for (var a = 0.0; a < math.pi * 2; a += 0.11 + rim.nextDouble() * 0.08) {
      final r = 11.0 + rim.nextDouble() * 9;
      final pt = Offset(mass.center.dx + math.cos(a) * (mass.width / 2 - r * 0.45),
          mass.center.dy + math.sin(a) * (mass.height / 2 - r * 0.45));
      if (pt.dy > 520) continue;
      k.drawCircle(pt, r, hair);
    }
    k.save();
    k.clipPath(Path()..addOval(mass));
    _texture(k, mass, 520, 9, 15);
    k.restore();
    // Soft rim light from the window side.
    k.drawArc(
      mass.deflate(6),
      math.pi * 0.95,
      math.pi * 0.55,
      false,
      Paint()
        ..color = _a(c.hairHighlight, 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawHairFront(Canvas k) {
    final hair = Paint()..color = c.hair;
    final w = 166 * fw;
    if (c.hairStyle == VectorHairStyle.bun) {
      final front = Path()
        ..moveTo(cx - w - 18, 500)
        ..cubicTo(cx - w - 40, 330, cx - 120, 205, cx, 205)
        ..cubicTo(cx + 120, 205, cx + w + 40, 330, cx + w + 18, 500)
        ..lineTo(cx + w, 450)
        ..cubicTo(cx + w - 6, 380, cx + 110, 318, cx + 30, 312)
        ..quadraticBezierTo(cx - 10, 318, cx - 40, 330)
        ..cubicTo(cx - 110, 330, cx - w + 6, 380, cx - w, 450)
        ..close();
      k.drawPath(front, hair);
      final gloss = Paint()
        ..color = _a(c.hairHighlight, 0.8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < 6; i++) {
        final o = i * 14.0;
        k.drawPath(
          Path()
            ..moveTo(cx - 30 - o, 320 - i * 6)
            ..quadraticBezierTo(cx - 140 - o * 0.6, 280 - i * 8, cx - 170 - o * 0.3, 420),
          gloss,
        );
      }
      return;
    }
    final front = Path()
      ..moveTo(cx - w - 34, 505)
      ..cubicTo(cx - w - 84, 380, cx - w - 34, 172, cx, 160)
      ..cubicTo(cx + w + 34, 172, cx + w + 84, 380, cx + w + 34, 505)
      ..lineTo(cx + w, 478)
      ..cubicTo(cx + w + 2, 400, cx + 120, 332, cx + 60, 320)
      ..cubicTo(cx + 25, 313, cx - 25, 313, cx - 60, 320)
      ..cubicTo(cx - 120, 332, cx - w - 2, 400, cx - w, 478)
      ..close();
    k.drawPath(front, hair);
    k.save();
    k.clipPath(front);
    _texture(k, Rect.fromLTRB(cx - w - 90, 150, cx + w + 90, 510), 260, 8, 13);
    k.restore();
    // Curly hairline edge.
    final rnd = math.Random(3);
    final edge = Path()
      ..moveTo(cx + w, 478)
      ..cubicTo(cx + w + 2, 400, cx + 120, 332, cx + 60, 320)
      ..cubicTo(cx + 25, 313, cx - 25, 313, cx - 60, 320)
      ..cubicTo(cx - 120, 332, cx - w - 2, 400, cx - w, 478);
    for (final m in edge.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10 + rnd.nextDouble() * 6) {
        final t = m.getTangentForOffset(d);
        if (t == null) continue;
        final n = Offset(-t.vector.dy, t.vector.dx); // points toward the face
        final r = 4.5 + rnd.nextDouble() * 3.5;
        k.drawCircle(t.position + n * (r * 0.15), r, hair);
      }
    }
  }

  void _texture(Canvas k, Rect area, int count, double rMin, double rMax, {bool circle = false}) {
    final rnd = math.Random(c.id.codeUnits.fold<int>(17, (h, u) => (h * 31 + u) & 0x3fffffff) ^ count);
    final light = Paint()
      ..color = _a(c.hairHighlight, 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    final dark = Paint()
      ..color = _a(const Color(0xFF000000), 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < count; i++) {
      final p = Offset(area.left + rnd.nextDouble() * area.width, area.top + rnd.nextDouble() * area.height);
      if (circle && (p - area.center).distance > area.width / 2) continue;
      final r = rMin + rnd.nextDouble() * (rMax - rMin);
      final start = rnd.nextDouble() * math.pi * 2;
      // Upper-left curls catch more light (window side).
      final lit = (p.dx - area.left) / area.width < 0.55 && rnd.nextDouble() < 0.7;
      k.drawArc(Rect.fromCircle(center: p, radius: r), start, 2.3, false, lit ? light : dark);
    }
  }

  // ── Figure (per frame) ────────────────────────────────────────────────
  void paintFigure(Canvas k, InterviewerPose p) {
    // Video-call framing: head and shoulders fill the tile.
    k.save();
    k.translate(cx, 760);
    k.scale(1.1);
    k.translate(-cx, -760);
    final breath = p.breath;
    // Body breathes.
    k.save();
    k.translate(cx, 1350);
    k.scale(1 + breath * 0.006, 1);
    k.translate(-cx, -1350 - breath * 5);
    k.drawPicture(body);
    k.restore();

    // Head group.
    final yaw = p.headYaw, pitch = p.headPitch;
    k.save();
    k.translate(yaw * 40, pitch * 40 - breath * 4);
    k.translate(cx, 690);
    k.rotate(p.headRoll);
    k.translate(-cx, -690);

    // Hair behind.
    k.save();
    k.translate(-yaw * 30, pitch * 15);
    k.drawPicture(hairBack);
    k.restore();

    final jaw = p.mouth.open * 16;
    final ox = yaw * 60, oy = pitch * 70;
    final fx = yaw * 160, fy = pitch * 180;

    // Ears.
    k.save();
    k.translate(yaw * 20, oy);
    _ears(k);
    k.restore();

    // Face shape and shading.
    k.save();
    k.translate(ox, oy);
    _buildFace(_face, jaw);
    k.drawPath(_face, _faceLight);
    k.drawPath(_face, _faceShade);
    k.drawPath(_face, _jawShade);
    _blushAndContours(k, p, fx - ox, fy - oy);
    k.restore();

    // Features.
    k.save();
    k.translate(fx, fy);
    _nose(k);
    _mouth(k, p);
    for (final s in const [-1.0, 1.0]) {
      _eye(k, p, s);
      _brow(k, p, s);
    }
    k.restore();

    // Hair in front.
    k.save();
    k.translate(yaw * 80, pitch * 60);
    k.drawPicture(hairFront);
    k.restore();

    // Earrings.
    if (c.hoopEarrings) {
      k.save();
      k.translate(yaw * 20, oy);
      final hoop = Paint()
        ..color = c.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4;
      for (final s in const [-1.0, 1.0]) {
        k.drawCircle(Offset(cx + s * 163 * fw, 566), 12, hoop);
      }
      k.restore();
    }
    k.restore(); // head group

    if (p.wave >= 0) _hand(k, p.wave);
    k.restore(); // framing
  }

  void _buildFace(Path f, double jaw) {
    final w = 172 * fw;
    const t = headTop;
    f
      ..reset()
      ..moveTo(cx, t)
      ..cubicTo(cx + w * 0.62, t, cx + w, t + 62, cx + w, t + 168)
      ..cubicTo(cx + w, t + 270 + jaw * 0.3, cx + w * 0.93, t + 338 + jaw * 0.5, cx + w * 0.70, t + 392 + jaw * 0.7)
      ..cubicTo(cx + w * 0.50, t + 440 + jaw, cx + w * 0.28, t + 456 + jaw, cx, t + 456 + jaw)
      ..cubicTo(cx - w * 0.28, t + 456 + jaw, cx - w * 0.50, t + 440 + jaw, cx - w * 0.70, t + 392 + jaw * 0.7)
      ..cubicTo(cx - w * 0.93, t + 338 + jaw * 0.5, cx - w, t + 270 + jaw * 0.3, cx - w, t + 168)
      ..cubicTo(cx - w, t + 62, cx - w * 0.62, t, cx, t)
      ..close();
  }

  void _ears(Canvas k) {
    for (final s in const [-1.0, 1.0]) {
      final ex = cx + s * 166 * fw;
      _p
        ..reset()
        ..moveTo(ex, 462)
        ..cubicTo(ex + s * 30, 446, ex + s * 44, 490, ex + s * 34, 518)
        ..cubicTo(ex + s * 28, 540, ex + s * 16, 560, ex - s * 2, 552)
        ..close();
      _fill
        ..shader = null
        ..color = s < 0 ? c.skin : Color.lerp(c.skin, c.skinShadow, 0.35)!;
      k.drawPath(_p, _fill);
      _stroke
        ..color = _a(c.skinShadow, 0.6)
        ..strokeWidth = 3;
      k.drawPath(
        _q
          ..reset()
          ..moveTo(ex + s * 8, 474)
          ..quadraticBezierTo(ex + s * 30, 480, ex + s * 22, 520),
        _stroke,
      );
    }
  }

  void _blushAndContours(Canvas k, InterviewerPose p, double dx, double dy) {
    final cheek = p.cheek;
    for (final s in const [-1.0, 1.0]) {
      k.save();
      k.translate(cx + s * 100 * fw + dx * 0.8, 566 - cheek * 7 + dy);
      k.scale(1.15, 0.85);
      _blushPaint.color = Color.fromRGBO(0, 0, 0, 0.10 + cheek * 0.14);
      k.drawCircle(Offset.zero, 50, _blushPaint);
      k.restore();
    }
    // Cheekbone highlight on the lit side, chin highlight.
    _fill
      ..shader = null
      ..color = _a(c.skinHighlight, 0.22);
    k.drawOval(Rect.fromCenter(center: Offset(cx - 108 * fw + dx * 0.8, 508 + dy), width: 70, height: 26), _fill);
    _fill.color = _a(c.skinHighlight, 0.18);
    k.drawOval(Rect.fromCenter(center: Offset(cx + dx, 694 + dy + p.mouth.open * 14), width: 54, height: 22), _fill);
  }

  void _nose(Canvas k) {
    // Shadow along the bridge (light from the left).
    _p
      ..reset()
      ..moveTo(cx + 14, 505)
      ..cubicTo(cx + 22, 525, cx + 27, 542, cx + 30, 558)
      ..lineTo(cx + 18, 560)
      ..cubicTo(cx + 16, 542, cx + 12, 525, cx + 8, 507)
      ..close();
    _fill
      ..shader = null
      ..color = _a(c.skinShadow, 0.2);
    k.drawPath(_p, _fill);
    _stroke
      ..color = _a(c.skinHighlight, 0.35)
      ..strokeWidth = 4;
    k.drawLine(Offset(cx - 11, 505), Offset(cx - 10, 545), _stroke);
    _fill.color = _a(c.skinHighlight, 0.38);
    k.drawOval(Rect.fromCenter(center: Offset(cx - 3, 563), width: 38, height: 24), _fill);
    // Nose wings.
    _stroke
      ..color = _a(c.skinShadow, 0.65)
      ..strokeWidth = 3.4;
    for (final s in const [-1.0, 1.0]) {
      k.drawPath(
        _q
          ..reset()
          ..moveTo(cx + s * 28, 564)
          ..quadraticBezierTo(cx + s * 40, 584, cx + s * 20, 593),
        _stroke,
      );
    }
    // Nostrils.
    _fill.color = const Color(0x8C2E1A10);
    k.drawOval(Rect.fromCenter(center: Offset(cx - 15, 590), width: 17, height: 7), _fill);
    k.drawOval(Rect.fromCenter(center: Offset(cx + 15, 590), width: 17, height: 7), _fill);
    _fill.color = _a(c.skinShadow, 0.16);
    k.drawOval(Rect.fromCenter(center: Offset(cx + 3, 600), width: 54, height: 10), _fill);
    // Philtrum.
    _stroke
      ..color = _a(c.skinShadow, 0.18)
      ..strokeWidth = 2.2;
    k.drawLine(Offset(cx - 7, 603), Offset(cx - 6, 618), _stroke);
    k.drawLine(Offset(cx + 7, 603), Offset(cx + 6, 618), _stroke);
  }

  void _eye(Canvas k, InterviewerPose p, double s) {
    final ecx = cx + s * 78 * (1 + (fw - 1) * 0.5);
    const ecy = eyeY;
    final o = (1 - p.blink).clamp(0.0, 1.0);
    final cheek = p.cheek;
    final widen = p.browRaise * 2.5 - p.browFurrow * 3;
    final inner = Offset(ecx - s * 41, ecy + 4);
    final outer = Offset(ecx + s * 42, ecy - 2 - cheek * 1.5);
    final lowY1 = ecy + 15 - cheek * 5;
    final lowY2 = ecy + 17 - cheek * 5;
    final closedY = ecy + 12 - cheek * 3;
    final up1 = _lerp(closedY, ecy - 20 - widen, o);
    final up2 = _lerp(closedY, ecy - 22 - widen, o);

    // Eye opening.
    _p
      ..reset()
      ..moveTo(inner.dx, inner.dy)
      ..cubicTo(ecx - s * 24, up1, ecx + s * 22, up2, outer.dx, outer.dy)
      ..cubicTo(ecx + s * 24, lowY1, ecx - s * 20, lowY2, inner.dx, inner.dy)
      ..close();

    if (o > 0.08) {
      _fill
        ..shader = null
        ..color = const Color(0xFFF2EAE3);
      k.drawPath(_p, _fill);
      k.save();
      k.clipPath(_p);
      // Iris follows gaze.
      final ix = ecx + p.gazeX * 13;
      final iy = ecy + 1 + p.gazeY * 7;
      k.save();
      k.translate(ix, iy);
      k.drawCircle(Offset.zero, 17.5, _irisPaint);
      _fill.color = const Color(0xFF0D0705);
      k.drawCircle(Offset.zero, 7.2, _fill);
      _fill.color = const Color(0xE6FFFFFF);
      k.drawCircle(const Offset(-5.5, -6), 3.8, _fill);
      _fill.color = const Color(0x80FFFFFF);
      k.drawCircle(const Offset(5, 4.5), 1.6, _fill);
      k.restore();
      // Shadow cast by the upper lid.
      k.save();
      k.translate(ecx, _lerp(closedY, ecy, o));
      k.drawRect(const Rect.fromLTRB(-50, -30, 50, 2), _lidShadow);
      k.restore();
      k.restore();
    }

    // Lash line along the upper lid (also the closed-eye line).
    _q
      ..reset()
      ..moveTo(inner.dx, inner.dy)
      ..cubicTo(ecx - s * 24, up1, ecx + s * 22, up2, outer.dx, outer.dy);
    _stroke
      ..color = const Color(0xFF1A0F0B)
      ..strokeWidth = 3.6;
    k.drawPath(_q, _stroke);
    // Outer lashes.
    _stroke.strokeWidth = 2.4;
    for (var i = 0; i < 3; i++) {
      final bx = outer.dx - s * (4 + i * 7);
      final by = _lerp(outer.dy, up2, 0.25 + i * 0.12) - 1;
      k.drawLine(Offset(bx, by), Offset(bx + s * 7, by - 6 + i * 1.5), _stroke);
    }
    // Lower lid.
    _q
      ..reset()
      ..moveTo(inner.dx + s * 4, inner.dy + 1)
      ..cubicTo(ecx - s * 18, lowY2 + 1, ecx + s * 22, lowY1 + 1, outer.dx - s * 3, outer.dy + 3);
    _stroke
      ..color = _a(c.skinShadow, 0.45)
      ..strokeWidth = 2;
    k.drawPath(_q, _stroke);
    // Crease.
    final lift = p.browRaise * 3;
    _q
      ..reset()
      ..moveTo(ecx - s * 32, ecy - 20 - lift)
      ..quadraticBezierTo(ecx + s * 4, ecy - 35 - lift, ecx + s * 40, ecy - 20 - lift);
    _stroke
      ..color = _a(c.skinShadow, 0.5)
      ..strokeWidth = 2.4;
    k.drawPath(_q, _stroke);
  }

  void _brow(Canvas k, InterviewerPose p, double s) {
    final r = p.browRaise * 9, f = p.browFurrow;
    final inner = Offset(cx + s * (40 - f * 4), 414 - r - p.browRaise * 3 + f * 7);
    final arch = Offset(cx + s * 86, 400 - r + f * 2);
    final outer = Offset(cx + s * 128, 413 - r * 0.6 - f * 1.5);
    _p
      ..reset()
      ..moveTo(inner.dx, inner.dy + 5)
      ..lineTo(inner.dx + s * 1, inner.dy - 6)
      ..cubicTo(inner.dx + s * 20, inner.dy - 12, arch.dx - s * 14, arch.dy - 5, arch.dx, arch.dy - 5)
      ..quadraticBezierTo(arch.dx + s * 26, arch.dy - 4, outer.dx, outer.dy)
      ..quadraticBezierTo(arch.dx + s * 22, arch.dy + 5, arch.dx, arch.dy + 4)
      ..cubicTo(arch.dx - s * 14, arch.dy + 4, inner.dx + s * 20, inner.dy + 1, inner.dx, inner.dy + 5)
      ..close();
    _fill
      ..shader = null
      ..color = _a(c.brow, 0.92);
    k.drawPath(_p, _fill);
  }

  void _mouth(Canvas k, InterviewerPose p) {
    final m = p.mouth;
    final smile = p.smile;
    final open = m.open, width = m.width, press = m.press, tuck = m.tuck;
    const my = 636.0;
    final hw = 60 + width * 16 + smile * 16 - press * 3;
    final cornerY = my + 1 - smile * 19 + open * 5;
    final gap = open * 44 * (1 - press);
    final round = width < 0 ? -width : 0.0;
    final upperThick = (14 + round * 3) * (1 - press * 0.3) * (1 - smile * 0.22);
    final lowerThick = (19 + round * 4) * (1 - press * 0.35);
    final upperInner = my - open * 3;
    final lowerInner = upperInner + gap - tuck * 5;
    final upperTop = upperInner - upperThick;
    final lowerBot = lowerInner + lowerThick;
    final ihw = hw * (0.86 - round * 0.3);
    final lx = cx - hw, rx = cx + hw;

    // Smile lines.
    _stroke
      ..color = _a(c.skinShadow, 0.10 + smile * 0.28)
      ..strokeWidth = 2.6;
    for (final s in const [-1.0, 1.0]) {
      k.drawPath(
        _q
          ..reset()
          ..moveTo(cx + s * 30, 594)
          ..quadraticBezierTo(cx + s * (hw + 22), 612, cx + s * (hw + 8), cornerY + 16),
        _stroke,
      );
    }

    // Opening (dark), only when the lips part.
    if (gap > 1.0) {
      _p
        ..reset()
        ..moveTo(lx, cornerY)
        ..cubicTo(cx - ihw, cornerY - gap * 0.12, cx - ihw * 0.55, upperInner, cx, upperInner)
        ..cubicTo(cx + ihw * 0.55, upperInner, cx + ihw, cornerY - gap * 0.12, rx, cornerY)
        ..cubicTo(cx + ihw, cornerY + gap * 0.55, cx + ihw * 0.55, lowerInner, cx, lowerInner)
        ..cubicTo(cx - ihw * 0.55, lowerInner, cx - ihw, cornerY + gap * 0.55, lx, cornerY)
        ..close();
      _fill
        ..shader = null
        ..color = const Color(0xFF2A1310);
      k.drawPath(_p, _fill);
      k.save();
      k.clipPath(_p);
      if (m.teeth > 0.05) {
        _fill.color = const Color(0xFFEFE8DF);
        final h = math.min(gap, 14.0) * m.teeth + 3;
        k.drawRRect(
          RRect.fromLTRBAndCorners(cx - ihw, upperInner - 6, cx + ihw, upperInner + h,
              bottomLeft: const Radius.circular(6), bottomRight: const Radius.circular(6)),
          _fill,
        );
        if (open > 0.45) {
          _fill.color = const Color(0xCCE2D9CE);
          k.drawRect(Rect.fromLTRB(cx - ihw * 0.8, lowerInner - 7 * m.teeth, cx + ihw * 0.8, lowerInner + 2), _fill);
        }
      }
      if (gap > 6) {
        _fill.color = const Color(0xFFA54E57);
        final ty = lowerInner - 2 - m.tongue * gap * 0.45;
        k.drawOval(Rect.fromCenter(center: Offset(cx, ty + 6), width: ihw * 1.25, height: 22), _fill);
      }
      k.restore();
    }

    // Upper lip.
    _p
      ..reset()
      ..moveTo(lx, cornerY)
      ..cubicTo(cx - hw * 0.8, cornerY - upperThick * 0.3, cx - hw * 0.38, upperTop - 1, cx - hw * 0.16, upperTop)
      ..quadraticBezierTo(cx - hw * 0.06, upperTop - 0.5, cx, upperTop + 3.5)
      ..quadraticBezierTo(cx + hw * 0.06, upperTop - 0.5, cx + hw * 0.16, upperTop)
      ..cubicTo(cx + hw * 0.38, upperTop - 1, cx + hw * 0.8, cornerY - upperThick * 0.3, rx, cornerY)
      ..cubicTo(cx + ihw, cornerY - gap * 0.12, cx + ihw * 0.55, upperInner + 1.5, cx, upperInner + 1.5)
      ..cubicTo(cx - ihw * 0.55, upperInner + 1.5, cx - ihw, cornerY - gap * 0.12, lx, cornerY)
      ..close();
    _fill.color = c.lipDark;
    k.drawPath(_p, _fill);

    // Lower lip.
    _p
      ..reset()
      ..moveTo(lx, cornerY)
      ..cubicTo(cx - ihw, cornerY + gap * 0.55, cx - ihw * 0.55, lowerInner - 1, cx, lowerInner - 1)
      ..cubicTo(cx + ihw * 0.55, lowerInner - 1, cx + ihw, cornerY + gap * 0.55, rx, cornerY)
      ..cubicTo(cx + hw * 0.78, lowerBot - 3, cx + hw * 0.36, lowerBot + 1, cx, lowerBot + 1)
      ..cubicTo(cx - hw * 0.36, lowerBot + 1, cx - hw * 0.78, lowerBot - 3, lx, cornerY)
      ..close();
    _fill.color = c.lip;
    k.drawPath(_p, _fill);
    _fill.color = _a(c.skinHighlight, 0.32);
    k.drawOval(
      Rect.fromCenter(center: Offset(cx - hw * 0.12, lowerInner + lowerThick * 0.45), width: hw * 0.6, height: lowerThick * 0.38),
      _fill,
    );

    // F / V: upper teeth rest on the lower lip.
    if (tuck > 0.3) {
      _fill.color = const Color(0xFFEFE8DF);
      k.drawRRect(
        RRect.fromLTRBAndCorners(cx - hw * 0.5, upperInner, cx + hw * 0.5, upperInner + 5 * tuck,
            bottomLeft: const Radius.circular(3), bottomRight: const Radius.circular(3)),
        _fill,
      );
    }

    // Seam between closed lips, and corner creases.
    if (gap <= 2) {
      _q
        ..reset()
        ..moveTo(lx, cornerY)
        ..cubicTo(cx - ihw, cornerY, cx - ihw * 0.55, upperInner + 1.5, cx, upperInner + 1.5)
        ..cubicTo(cx + ihw * 0.55, upperInner + 1.5, cx + ihw, cornerY, rx, cornerY);
      _stroke
        ..color = const Color(0xB33A1915)
        ..strokeWidth = 2.2;
      k.drawPath(_q, _stroke);
    }
    _fill.color = _a(c.skinShadow, 0.35 + smile * 0.2);
    k.drawCircle(Offset(lx - 1, cornerY), 2.6, _fill);
    k.drawCircle(Offset(rx + 1, cornerY), 2.6, _fill);
    if (smile > 0.2) {
      _stroke
        ..color = _a(c.skinShadow, (smile - 0.2) * 0.6)
        ..strokeWidth = 2.2;
      for (final s in const [-1.0, 1.0]) {
        final x = s < 0 ? lx : rx;
        k.drawPath(
          _q
            ..reset()
            ..moveTo(x - s * 2, cornerY + 5)
            ..quadraticBezierTo(x + s * 7, cornerY + 1, x + s * 5, cornerY - 7),
          _stroke,
        );
      }
    }
    // Chin crease.
    _stroke
      ..color = _a(c.skinShadow, 0.16)
      ..strokeWidth = 2.4;
    k.drawPath(
      _q
        ..reset()
        ..moveTo(cx - 22, lowerBot + 15 + open * 8)
        ..quadraticBezierTo(cx, lowerBot + 21 + open * 8, cx + 22, lowerBot + 15 + open * 8),
      _stroke,
    );
  }

  void _hand(Canvas k, double w) {
    final raise = _smooth(0, 0.18, w) * (1 - _smooth(0.82, 1, w));
    if (raise <= 0.001) return;
    final swing = math.sin(w * math.pi * 2 * 3) * 0.2 * raise;
    const elbow = Offset(955, 1450);
    final wrist = Offset.lerp(const Offset(960, 1560), const Offset(828, 900), raise)!;

    final sleeve = Paint()
      ..color = c.blazer
      ..strokeWidth = 84
      ..strokeCap = StrokeCap.round;
    final arm = Paint()
      ..color = c.skin
      ..strokeWidth = 62
      ..strokeCap = StrokeCap.round;
    final cuffEnd = Offset.lerp(elbow, wrist, 0.8)!;
    k.drawLine(elbow, wrist, arm);
    k.drawLine(elbow + const Offset(0, 80), cuffEnd, sleeve);
    k.drawLine(
      cuffEnd,
      Offset.lerp(elbow, wrist, 0.84)!,
      Paint()
        ..color = c.blouse
        ..strokeWidth = 70
        ..strokeCap = StrokeCap.butt,
    );

    k.save();
    k.translate(wrist.dx, wrist.dy);
    k.rotate(swing - 0.12);
    k.scale(1.3);
    // Palm and fingers (palm toward the viewer).
    k.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: const Offset(0, -46), width: 80, height: 84), const Radius.circular(28)), _handPaint);
    const lens = [50.0, 58.0, 56.0, 46.0];
    for (var i = 0; i < 4; i++) {
      k.save();
      k.translate(-28 + i * 18.6, -80);
      k.rotate((i - 1.5) * 0.07);
      k.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-8.5, -lens[i], 17, lens[i] + 10), const Radius.circular(8.5)), _handPaint);
      k.restore();
    }
    k.save();
    k.translate(-38, -40);
    k.rotate(-0.85);
    k.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-10, -46, 20, 50), const Radius.circular(10)), _handPaint);
    k.restore();
    _stroke
      ..color = _a(c.skinShadow, 0.35)
      ..strokeWidth = 2.2;
    for (var i = 0; i < 3; i++) {
      final x = -18.6 + i * 18.6;
      k.drawLine(Offset(x, -82), Offset(x, -98), _stroke);
    }
    k.drawPath(_q..reset()..moveTo(-24, -40)..quadraticBezierTo(0, -30, 22, -46), _stroke);
    k.restore();
  }
}
