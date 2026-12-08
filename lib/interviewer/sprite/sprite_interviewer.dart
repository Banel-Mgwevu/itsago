import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../interviewer_pose.dart';
import '../interviewer_renderer.dart';
import '../interviewer_state.dart';
import '../viseme.dart';
import 'character_manifest.dart';
import 'character_pack_loader.dart';

/// Draws an interviewer from a character pack of layered images: body (or
/// an idle / listening loop), a head layer that turns, nods and tilts with
/// the pose, blink frames, 12 viseme mouths, and smile / nod overlays.
///
/// Presentation only, like every renderer: the controller decides what she
/// does; this draws the pose.
class SpriteInterviewer extends InterviewerRenderer {
  SpriteInterviewer({
    required CharacterPackLoader loader,
    this.preferredId,
    this.allowPlaceholders = false,
    double Function()? clock,
  })  : _loader = loader,
        _clock = clock;

  final CharacterPackLoader _loader;

  /// Character to use if installed; otherwise the first valid pack.
  final String? preferredId;

  /// Allow placeholder packs (tests and debug tooling only).
  final bool allowPlaceholders;

  /// Seconds since start, for frame loops. Injectable for deterministic
  /// tests; defaults to a stopwatch.
  final double Function()? _clock;
  final Stopwatch _watch = Stopwatch();

  LoadedCharacterPack? _pack;
  bool _disposed = false;
  bool _failed = false;

  @override
  String get kind => 'sprite';

  @override
  String? get characterId => _pack?.manifest.id;

  @override
  String? get characterName => _pack?.manifest.name;

  bool get isReady => _pack != null && !_pack!.isDisposed;

  /// Loaded manifest (null until [initialize] succeeds).
  CharacterManifest? get manifest => _pack?.manifest;

  double get _now => _clock?.call() ?? _watch.elapsedMicroseconds / 1e6;

  @override
  Future<void> initialize() async {
    if (_disposed) throw InterviewerRendererException('renderer already disposed');
    if (_pack != null) return;
    final packs = await _loader.discover(includePlaceholders: allowPlaceholders);
    if (packs.isEmpty) throw InterviewerRendererException('no valid character packs installed');
    final info = packs.firstWhere((p) => p.id == preferredId, orElse: () => packs.first);
    try {
      final pack = await _loader.load(info);
      if (_disposed) {
        pack.dispose();
        throw InterviewerRendererException('renderer disposed while loading');
      }
      _pack = pack;
      _watch.start();
    } on CharacterPackException catch (e) {
      throw InterviewerRendererException('character pack "${info.id}" failed', cause: e);
    }
  }

  @override
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame) =>
      CustomPaint(painter: _SpritePainter(this, pose, frame), size: Size.infinite);

  @override
  void dispose() {
    _disposed = true;
    _watch.stop();
    _pack?.dispose();
    _pack = null;
  }

  /// Cover-fit of the character canvas into [size], cropping mostly from
  /// the bottom so the face stays in view (same framing as the vector art).
  static (double, double, double) fit(Size size, Size canvas) {
    final s = math.max(size.width / canvas.width, size.height / canvas.height);
    final dx = (size.width - canvas.width * s) / 2;
    final dy = (size.height - canvas.height * s) * 0.3;
    return (s, dx, dy);
  }

  // Reused paints: no per-frame allocation.
  final Paint _paint = Paint()..filterQuality = FilterQuality.medium;
  final Paint _fade = Paint()..filterQuality = FilterQuality.medium;

  void _paintFrame(Canvas canvas, Size size, InterviewerPose p) {
    final pack = _pack;
    if (pack == null || pack.isDisposed || _failed) return;
    try {
      _draw(canvas, size, p, pack);
    } catch (e, st) {
      _failed = true; // report once, stop drawing
      scheduleMicrotask(() => onFailure?.call(e, st));
    }
  }

  void _draw(Canvas canvas, Size size, InterviewerPose p, LoadedCharacterPack pack) {
    final m = pack.manifest;
    final (s, dx, dy) = fit(size, m.canvas);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(dx, dy);
    canvas.scale(s);

    final full = Offset.zero & m.canvas;
    void drawFull(String? path) {
      final img = pack.maybe(path);
      if (img != null) canvas.drawImageRect(img, _src(img), full, _paint);
    }

    void slot(String path, SpriteSlot slot, {Offset shift = Offset.zero, Paint? paint}) {
      final img = pack.image(path);
      final dst = Rect.fromCenter(center: slot.anchor + shift, width: slot.size.width, height: slot.size.height);
      canvas.drawImageRect(img, _src(img), dst, paint ?? _paint);
    }

    drawFull(m.background);

    // Body: breathing lift, optionally a looping sequence for the state.
    final breathLift = -p.breath * m.motion.breathPx;
    canvas.save();
    canvas.translate(0, breathLift);
    final loop = _loopFor(m, p);
    if (loop != null) {
      final i = (_now * loop.fps).floor() % loop.frames.length;
      drawFull(loop.frames[i]);
    } else {
      drawFull(m.body);
    }
    canvas.restore();

    // Head group: turn, nod and tilt about the neck.
    final hx = p.headYaw / 0.1 * m.motion.yawPx;
    final hy = p.headPitch / 0.1 * m.motion.pitchPx + breathLift * 0.6;
    canvas.save();
    canvas.translate(m.headPivot.dx + hx, m.headPivot.dy + hy);
    canvas.rotate(p.headRoll * m.motion.rollScale);
    canvas.translate(-m.headPivot.dx, -m.headPivot.dy);

    drawFull(m.head);

    // Eyes: open, or the blink frame for the current lid position.
    final gaze = Offset(p.gazeX * m.motion.gazePx, p.gazeY * m.motion.gazePx * 0.5);
    slot(eyeFrame(m, p.blink), m.eyes, shift: gaze);

    // Mouth: nearest viseme to the smoothed mouth shape; rest when silent.
    final v = p.talking || p.mouth.open > 0.02 ? p.mouth.nearestViseme() : Viseme.rest;
    slot(m.visemes[v]!, m.mouth);

    if (m.smile != null && m.smile!.followsHead && p.smile > 0.02) {
      _fade.color = Color.fromRGBO(0, 0, 0, p.smile.clamp(0.0, 1.0));
      slot(m.smile!.image, m.smile!.slot, paint: _fade);
    }
    if (m.nod != null && p.headPitch > 0.01) {
      _fade.color = Color.fromRGBO(0, 0, 0, (p.headPitch / 0.08).clamp(0.0, 1.0));
      slot(m.nod!.image, m.nod!.slot, paint: _fade);
    }

    drawFull(m.hairFront);
    canvas.restore(); // head

    if (m.smile != null && !m.smile!.followsHead && p.smile > 0.02) {
      _fade.color = Color.fromRGBO(0, 0, 0, p.smile.clamp(0.0, 1.0));
      slot(m.smile!.image, m.smile!.slot, paint: _fade);
    }
    canvas.restore();
  }

  static Rect _src(ui.Image i) => Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());

  /// The loop for the current state, if the pack has one.
  static SpriteLoop? _loopFor(CharacterManifest m, InterviewerPose p) => switch (p.state) {
        InterviewerState.goodbye => m.loops['goodbye'] ?? m.loops['idle'],
        InterviewerState.listening => m.loops['listening'] ?? m.loops['idle'],
        _ => m.loops['idle'],
      };

  /// Eye image for a lid position: open below 0.2, then the blink frames
  /// in order (half-closed .. closed).
  static String eyeFrame(CharacterManifest m, double blink) {
    if (blink < 0.2 || m.blinkFrames.isEmpty) return m.eyesOpen;
    final n = m.blinkFrames.length;
    final i = (((blink - 0.2) / 0.8) * n).floor().clamp(0, n - 1);
    return m.blinkFrames[i];
  }
}

class _SpritePainter extends CustomPainter {
  _SpritePainter(this.r, this.pose, Listenable frame) : super(repaint: frame);
  final SpriteInterviewer r;
  final InterviewerPose pose;

  @override
  void paint(Canvas canvas, Size size) => r._paintFrame(canvas, size, pose);

  @override
  bool shouldRepaint(_SpritePainter old) => old.r != r || old.pose != pose;
}
