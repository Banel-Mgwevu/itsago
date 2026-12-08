import 'dart:math' as math;

import 'interviewer_pose.dart';
import 'interviewer_state.dart';

/// The interviewer's non-speech body language: breathing, blinks, gaze,
/// head movement, nods, expressions and the goodbye wave.
///
/// Renderer-independent and deterministic: the same seed and the same
/// sequence of [tick] calls always produce the same poses (golden tests
/// rely on this). Timings are randomised within ranges, and head motion is
/// a sum of incommensurate sines, so the loop never visibly repeats.
class InterviewerBehavior {
  InterviewerBehavior({int seed = 0, this.reduceMotion = false}) : _rnd = math.Random(seed) {
    _p1 = _rnd.nextDouble() * math.pi * 2;
    _p2 = _rnd.nextDouble() * math.pi * 2;
    _p3 = _rnd.nextDouble() * math.pi * 2;
    _p4 = _rnd.nextDouble() * math.pi * 2;
    _p5 = _rnd.nextDouble() * math.pi * 2;
    _p6 = _rnd.nextDouble() * math.pi * 2;
    _breathPeriod = _range(3.8, 4.8);
    _nextBlink = _range(0.8, 2.5);
    _nextSaccade = _range(0.6, 1.6);
  }

  final math.Random _rnd;

  /// System "reduce motion": no breathing or head movement, minimal eye
  /// movement and blinking. The mouth still animates during speech.
  bool reduceMotion;

  double _t = 0;
  late final double _p1, _p2, _p3, _p4, _p5, _p6;

  // Breathing
  double _breathPhase = 0;
  late double _breathPeriod;

  // Blinks
  late double _nextBlink;
  double _blinkStart = -10;
  bool _doubleBlink = false;

  // Gaze
  late double _nextSaccade;
  double _gazeTX = 0, _gazeTY = 0;

  // Head
  double _motionAmp = 1.0;
  double _tiltRoll = 0, _tiltPitch = 0, _tiltYaw = 0;
  double _nodStart = -10;
  double _nodLength = 0.8;
  bool _nodDouble = false;
  double _nextNod = 8;
  double _speechBob = 0;

  // Expression
  double _smileBoost = 0;
  double _waveStart = -1;

  InterviewerState _lastState = InterviewerState.connecting;

  static const double blinkClose = 0.07, blinkHold = 0.03, blinkOpen = 0.12;
  static const double waveLength = 2.0;

  double _range(double a, double b) => a + _rnd.nextDouble() * (b - a);

  /// Advances by [dt] seconds and writes body language into [pose]. The
  /// mouth is not touched (speech owns it); [pose].mouth.open is read for a
  /// subtle head bob while talking.
  void tick(double dt, InterviewerPose pose) {
    if (dt <= 0) return;
    _t += dt;
    final state = pose.state;
    final style = pose.style;
    if (state != _lastState) _onStateChange(_lastState, state, style);
    _lastState = state;

    _breathe(dt, pose);
    _blink(pose);
    _gaze(dt, pose);
    _head(dt, pose);
    _expression(dt, pose);
    _waveTick(pose);
  }

  void _onStateChange(InterviewerState from, InterviewerState to, InterviewerStyle style) {
    switch (to) {
      case InterviewerState.idle when from == InterviewerState.connecting:
        _smileBoost = style == InterviewerStyle.pressure ? 0.15 : 0.35; // welcome
      case InterviewerState.listening:
        _nextNod = _t + _nodInterval(style);
      case InterviewerState.thinking:
        // Acknowledge the answer, then look away briefly to think.
        if (style != InterviewerStyle.pressure && !reduceMotion) _startNod(twice: false);
        _nextSaccade = _t + 0.25;
        if (_rnd.nextDouble() < 0.4) _blinkStart = _t + 0.1;
      case InterviewerState.goodbye:
        _smileBoost = 0.2;
        if (!reduceMotion) _waveStart = _t + 0.4;
      default:
        break;
    }
  }

  double _nodInterval(InterviewerStyle s) => switch (s) {
        InterviewerStyle.friendly => _range(6, 10),
        InterviewerStyle.neutral => _range(7, 12),
        InterviewerStyle.pressure => _range(13, 20),
      };

  void _breathe(double dt, InterviewerPose pose) {
    if (reduceMotion) {
      pose.breath = 0;
      return;
    }
    _breathPhase += dt * 2 * math.pi / _breathPeriod;
    if (_breathPhase >= 2 * math.pi) {
      _breathPhase -= 2 * math.pi;
      _breathPeriod = _range(3.8, 4.8);
    }
    final amp = pose.state == InterviewerState.speaking ? 0.7 : 1.0;
    pose.breath = (1 - math.cos(_breathPhase)) / 2 * amp;
  }

  void _blink(InterviewerPose pose) {
    if (_t >= _nextBlink) {
      _blinkStart = _t;
      _doubleBlink = !reduceMotion && _rnd.nextDouble() < 0.15;
      final (lo, hi) = reduceMotion
          ? (5.0, 8.0)
          : switch (pose.state) {
              InterviewerState.speaking => (2.5, 5.0),
              InterviewerState.listening => (3.5, 6.5),
              InterviewerState.thinking => (2.5, 4.5),
              _ => (3.0, 6.0),
            };
      _nextBlink = _t + _range(lo, hi);
    }
    var v = _blinkCurve(_t - _blinkStart);
    if (_doubleBlink) v = math.max(v, _blinkCurve(_t - _blinkStart - 0.30) * 0.9);
    pose.blink = v;
  }

  static double _blinkCurve(double e) {
    if (e < 0) return 0;
    if (e < blinkClose) return e / blinkClose;
    if (e < blinkClose + blinkHold) return 1;
    final o = e - blinkClose - blinkHold;
    if (o < blinkOpen) return 1 - _easeOut(o / blinkOpen);
    return 0;
  }

  static double _easeOut(double x) => 1 - (1 - x) * (1 - x);

  void _gaze(double dt, InterviewerPose pose) {
    final scale = reduceMotion ? 0.3 : 1.0;
    if (_t >= _nextSaccade) {
      final state = pose.state;
      double interval;
      switch (state) {
        case InterviewerState.thinking:
          final side = _rnd.nextBool() ? 1.0 : -1.0;
          _gazeTX = side * _range(0.28, 0.4);
          _gazeTY = -_range(0.25, 0.4);
          interval = _range(1.2, 2.2);
        case InterviewerState.listening:
          final centre = _rnd.nextDouble() < 0.9;
          _gazeTX = centre ? _range(-0.04, 0.04) : _range(-0.15, 0.15);
          _gazeTY = centre ? _range(-0.03, 0.03) : _range(-0.08, 0.08);
          interval = _range(2.0, 4.0);
        case InterviewerState.speaking:
          final centre = _rnd.nextDouble() < 0.8;
          _gazeTX = centre ? _range(-0.06, 0.06) : _range(-0.25, 0.25);
          _gazeTY = centre ? _range(-0.04, 0.04) : _range(-0.1, 0.1);
          interval = _range(1.5, 3.5);
        case InterviewerState.goodbye:
          _gazeTX = 0;
          _gazeTY = 0;
          interval = 3;
        default:
          final centre = _rnd.nextDouble() < 0.65;
          _gazeTX = centre ? _range(-0.05, 0.05) : _range(-0.3, 0.3);
          _gazeTY = centre ? _range(-0.04, 0.04) : _range(-0.15, 0.15);
          interval = _range(1.2, 3.2);
      }
      _nextSaccade = _t + interval * (reduceMotion ? 1.8 : 1.0);
    }
    // Saccades are fast (~40 ms time constant).
    final k = 1 - math.exp(-dt / 0.04);
    pose.gazeX += (_gazeTX * scale - pose.gazeX) * k;
    pose.gazeY += (_gazeTY * scale - pose.gazeY) * k;
  }

  void _startNod({required bool twice}) {
    _nodStart = _t;
    _nodDouble = twice;
    _nodLength = twice ? 1.1 : 0.8;
  }

  double _nodOffset() {
    final e = _t - _nodStart;
    if (e < 0 || e > _nodLength) return 0;
    final p = e / _nodLength;
    if (!_nodDouble) return 0.075 * math.sin(math.pi * p);
    // Two smaller dips.
    return 0.055 * math.sin(2 * math.pi * p).abs();
  }

  void _head(double dt, InterviewerPose pose) {
    if (reduceMotion) {
      pose.headYaw = 0;
      pose.headPitch = 0;
      pose.headRoll = 0;
      return;
    }
    final state = pose.state;
    final ampTarget = switch (state) {
      InterviewerState.speaking => 1.5,
      InterviewerState.listening => 0.55,
      InterviewerState.thinking => 0.4,
      InterviewerState.connecting => 0.6,
      _ => 1.0,
    };
    _motionAmp += (ampTarget - _motionAmp) * (1 - math.exp(-dt / 0.8));

    final (tr, tp, ty) = switch (state) {
      InterviewerState.listening => (0.06, 0.0, 0.0),
      InterviewerState.thinking => (-0.035, -0.03, 0.05),
      _ => (0.0, 0.0, 0.0),
    };
    final kt = 1 - math.exp(-dt / 0.7);
    _tiltRoll += (tr - _tiltRoll) * kt;
    _tiltPitch += (tp - _tiltPitch) * kt;
    _tiltYaw += (ty - _tiltYaw) * kt;

    if (state == InterviewerState.listening && _t >= _nextNod) {
      _startNod(twice: _rnd.nextDouble() < 0.35);
      _nextNod = _t + _nodInterval(pose.style);
    }

    _speechBob += (pose.mouth.open - _speechBob) * (1 - math.exp(-dt / 0.15));

    const deg = math.pi / 180;
    final t = _t;
    final yaw = 2.2 * deg * (0.6 * math.sin(2 * math.pi * 0.071 * t + _p1) + 0.4 * math.sin(2 * math.pi * 0.173 * t + _p2));
    final pitch = 1.3 * deg * (0.6 * math.sin(2 * math.pi * 0.093 * t + _p3) + 0.4 * math.sin(2 * math.pi * 0.227 * t + _p4));
    final roll = 1.0 * deg * (0.6 * math.sin(2 * math.pi * 0.061 * t + _p5) + 0.4 * math.sin(2 * math.pi * 0.149 * t + _p6));

    pose.headYaw = yaw * _motionAmp + _tiltYaw;
    pose.headPitch = pitch * _motionAmp + _tiltPitch + _nodOffset() + _speechBob * 0.012;
    pose.headRoll = roll * _motionAmp + _tiltRoll;
  }

  void _expression(double dt, InterviewerPose pose) {
    final s = pose.style;
    final st = pose.state;
    double smile, raise, furrow;
    switch (s) {
      case InterviewerStyle.friendly:
        smile = switch (st) {
          InterviewerState.speaking => 0.32,
          InterviewerState.listening => 0.42,
          InterviewerState.thinking => 0.14,
          InterviewerState.goodbye => 0.85,
          _ => 0.5,
        };
        raise = switch (st) {
          InterviewerState.listening => 0.2,
          InterviewerState.speaking => 0.08,
          InterviewerState.goodbye => 0.15,
          _ => 0.04,
        };
        furrow = st == InterviewerState.thinking ? 0.3 : 0.0;
      case InterviewerStyle.neutral:
        smile = switch (st) {
          InterviewerState.speaking => 0.12,
          InterviewerState.listening => 0.18,
          InterviewerState.thinking => 0.04,
          InterviewerState.goodbye => 0.6,
          _ => 0.22,
        };
        raise = st == InterviewerState.listening ? 0.1 : 0.02;
        furrow = st == InterviewerState.thinking ? 0.25 : 0.0;
      case InterviewerStyle.pressure:
        smile = switch (st) {
          InterviewerState.goodbye => 0.35,
          InterviewerState.listening => 0.04,
          _ => 0.02,
        };
        raise = 0.0;
        furrow = switch (st) {
          InterviewerState.thinking => 0.42,
          InterviewerState.listening => 0.22,
          InterviewerState.speaking => 0.15,
          _ => 0.12,
        };
    }
    // Slight, slow expression drift while idle so she never looks frozen.
    if (st == InterviewerState.idle && !reduceMotion) {
      smile += 0.06 * math.sin(2 * math.pi * _t / 11.0 + _p2);
    }
    _smileBoost *= math.exp(-dt / 2.5);
    smile = (smile + _smileBoost).clamp(0.0, 1.0);
    // Brows move a little with speech emphasis.
    raise = (raise + pose.mouth.open * 0.12).clamp(0.0, 1.0);

    final k = 1 - math.exp(-dt / 0.35);
    pose.smile += (smile - pose.smile) * k;
    pose.browRaise += (raise - pose.browRaise) * k;
    pose.browFurrow += (furrow - pose.browFurrow) * k;
    pose.cheek = pose.smile * 0.8;
  }

  void _waveTick(InterviewerPose pose) {
    if (_waveStart < 0 || _t < _waveStart) {
      pose.wave = -1;
      return;
    }
    final p = (_t - _waveStart) / waveLength;
    pose.wave = p >= 1 ? -1 : p;
  }
}
