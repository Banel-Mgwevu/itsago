import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../app_log.dart';
import 'interviewer_behavior.dart';
import 'interviewer_monitor.dart';
import 'interviewer_pose.dart';
import 'interviewer_renderer.dart';
import 'interviewer_state.dart';
import 'interviewer_state_machine.dart';
import 'speech_animation_synchronizer.dart';
import 'speech_events.dart';
import 'viseme.dart';

/// Why the animated interviewer stopped (the interview carries on in voice
/// mode).
class InterviewerFailure {
  InterviewerFailure(this.reason, this.error, [this.stack]);
  final String reason; // 'init' | 'timeout' | 'render'
  final Object error;
  final StackTrace? stack;
  @override
  String toString() => 'InterviewerFailure($reason: $error)';
}

/// A Listenable the controller fires when a repaint is due.
class InterviewerFrameNotifier extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// Drives the animated interviewer: state, speech sync, body language and
/// the renderer's lifecycle.
///
/// Presentation only: it never asks questions, records, transcribes or
/// scores. It reacts to interviewer speech events and to three cues from
/// the interview screen (candidate's turn started/ended, sign-off).
class InterviewerController {
  InterviewerController({
    required this.renderer,
    required String name,
    InterviewerStyle style = InterviewerStyle.friendly,
    int seed = 0,
    bool reduceMotion = false,
    this.monitor = const NoopInterviewerMonitor(),
  })  : _fallbackName = name,
        _behavior = InterviewerBehavior(seed: seed, reduceMotion: reduceMotion),
        _machine = InterviewerStateMachine() {
    pose.style = style;
    pose.state = _machine.state;
    renderer.onFailure = (e, s) => reportFailure('render', e, s);
  }

  final InterviewerRenderer renderer;

  /// Crashlytics / Analytics hooks (no personal data).
  final InterviewerMonitor monitor;
  bool _lipSyncReported = false;

  final String _fallbackName;

  /// The interviewer's name: the loaded character's, else the default.
  String get name => renderer.characterName ?? _fallbackName;

  final InterviewerStateMachine _machine;
  final InterviewerBehavior _behavior;
  final SpeechAnimationSynchronizer sync = SpeechAnimationSynchronizer();

  /// The pose renderers draw (reused every frame).
  final InterviewerPose pose = InterviewerPose();
  final MouthPose _mouthTarget = MouthPose();

  final ValueNotifier<InterviewerState> state = ValueNotifier(InterviewerState.connecting);

  /// True while the interviewer is talking (drives the UI speaking ring).
  final ValueNotifier<bool> speaking = ValueNotifier(false);

  /// Set once if the animated interviewer fails; the screen then switches to
  /// the voice-only interviewer.
  final ValueNotifier<InterviewerFailure?> failure = ValueNotifier(null);

  final InterviewerFrameNotifier frame = InterviewerFrameNotifier();

  StreamSubscription<InterviewerSpeechEvent>? _speechSub;
  bool _disposed = false;
  bool _candidateTurn = false;
  bool _awaitingReply = false;
  bool _goodbyePending = false;
  double _now = 0;
  double _thinkingSince = 0;
  double _lastStateChange = -10;
  double _lastNotify = -10;

  /// Max frame rate while nothing fast is moving (idle, listening).
  static const double slowFrameInterval = 1 / 30;

  /// Thinking never lasts longer than this without speech (avoids a stuck
  /// pose if a speech request silently fails).
  static const double maxThinking = 10;

  bool get isDisposed => _disposed;
  bool get reduceMotion => _behavior.reduceMotion;
  set reduceMotion(bool v) => _behavior.reduceMotion = v;
  InterviewerStyle get style => pose.style;

  /// Loads the renderer. Resolves true when the interviewer is ready
  /// (connecting -> idle), false on failure or timeout (-> error).
  Future<bool> initialize({Duration timeout = const Duration(seconds: 6)}) async {
    if (_disposed) return false;
    try {
      await renderer.initialize().timeout(timeout);
      if (_disposed) return false;
      _setState(InterviewerState.idle);
      monitor.rendererShown(renderer.kind, renderer.characterId);
      return true;
    } on TimeoutException catch (e, s) {
      reportFailure('timeout', e, s);
      return false;
    } catch (e, s) {
      reportFailure('init', e, s);
      return false;
    }
  }

  /// Follows interviewer speech. Call once.
  void attachSpeech(Stream<InterviewerSpeechEvent> events) {
    _speechSub?.cancel();
    _speechSub = events.listen(onSpeechEvent);
  }

  /// Handles one speech event (public for tests).
  void onSpeechEvent(InterviewerSpeechEvent e) {
    if (_disposed) return;
    final signal = sync.handle(e, _now);
    if (!_lipSyncReported && sync.untimedUtterances > 0) {
      // Real audio timing never arrived: the mouth ran on the estimate.
      _lipSyncReported = true; // once per interview
      monitor.nonFatal('lipsync_fallback', StateError('no timing events from ${sync.source.name}'));
    }
    switch (signal) {
      case SpeechSignal.requested:
        // Audio is being prepared. Not a state change on its own: after an
        // answer she is already thinking; at the start she stays welcoming.
        break;
      case SpeechSignal.started:
        _awaitingReply = false;
      case SpeechSignal.ended:
        if (e is SpeechEnded) _awaitingReply = false;
      case SpeechSignal.none:
        break;
    }
    speaking.value = sync.isSpeaking;
    _reconcile();
  }

  /// The candidate's answer started (true) or ended (false).
  void setCandidateTurn(bool active) {
    if (_disposed || active == _candidateTurn) return;
    _candidateTurn = active;
    if (!active) {
      _awaitingReply = true; // she considers the answer before replying
      _thinkingSince = _now;
    }
    _reconcile();
  }

  /// The interview is ending: smile, wave, say goodbye.
  void beginGoodbye() {
    if (_disposed) return;
    _goodbyePending = true;
    _reconcile();
  }

  void _reconcile() {
    final cur = _machine.state;
    if (cur == InterviewerState.connecting || cur == InterviewerState.error) return;
    final InterviewerState next;
    if (_goodbyePending) {
      next = InterviewerState.goodbye;
    } else if (sync.isSpeaking) {
      next = InterviewerState.speaking;
    } else if (_candidateTurn) {
      next = InterviewerState.listening;
    } else if (_awaitingReply) {
      next = InterviewerState.thinking;
    } else {
      next = InterviewerState.idle;
    }
    if (next == InterviewerState.thinking && cur != InterviewerState.thinking) {
      _thinkingSince = _now;
    }
    _setState(next);
  }

  void _setState(InterviewerState s) {
    if (_machine.transition(s)) {
      pose.state = s;
      state.value = s;
      _lastStateChange = _now;
      renderer.onStateChanged(s);
    }
  }

  /// Reports a failure: logs it, frees the renderer, and tells the screen
  /// to continue in voice mode. Only the first failure counts.
  void reportFailure(String reason, Object error, [StackTrace? stack]) {
    if (failure.value != null || _disposed) return;
    appLog('Interviewer: $reason failure - $error');
    final kind = renderer.kind;
    monitor.nonFatal(switch (reason) { 'init' => 'renderer_init', 'timeout' => 'renderer_timeout', _ => reason }, error, stack);
    monitor.fallback(kind, 'voice', reason);
    _setState(InterviewerState.error);
    speaking.value = false;
    sync.reset();
    try {
      renderer.dispose();
    } catch (_) {}
    failure.value = InterviewerFailure(reason, error, stack);
  }

  /// Advances animation by [elapsed] (from the view's ticker or a fake
  /// clock in tests). Notifies [frame] when a repaint is due.
  void tick(Duration elapsed) {
    if (_disposed) return;
    // Cap the step so a resumed app or a long frame doesn't jump.
    final dt = math.min(elapsed.inMicroseconds / 1e6, 0.1);
    if (dt <= 0) return;
    _now += dt;

    if (_machine.state == InterviewerState.thinking && _now - _thinkingSince > maxThinking) {
      _awaitingReply = false;
      _reconcile();
    }

    _behavior.tick(dt, pose);

    // Mouth: speech owns it; it rests whenever there is no active speech.
    sync.sample(_now, _mouthTarget);
    pose.mouth.approach(_mouthTarget, 1 - math.exp(-dt / 0.035));
    pose.talking = sync.audibleAt(_now);

    final fast = pose.talking ||
        pose.blink > 0 ||
        pose.wave >= 0 ||
        pose.mouth.open > 0.01 ||
        _now - _lastStateChange < 0.8;
    if (fast || _now - _lastNotify >= slowFrameInterval) {
      _lastNotify = _now;
      frame.fire();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _speechSub?.cancel();
    _speechSub = null;
    sync.reset();
    try {
      renderer.dispose();
    } catch (_) {}
    frame.dispose();
    state.dispose();
    speaking.dispose();
    failure.dispose();
  }
}
