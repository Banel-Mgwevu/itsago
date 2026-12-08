import 'speech_events.dart';
import 'viseme.dart';

/// What a speech event changed, for the controller's state machine.
enum SpeechSignal { none, requested, started, ended }

/// Turns interviewer speech events into a target mouth pose.
///
/// Accuracy (see docs/animated-interviewer.md, "Lip sync"):
/// - Start and stop follow the real audio player events.
/// - Cloud audio: a text-derived viseme timeline is stretched to the real
///   audio duration and driven by the real playback position.
/// - Device TTS: the timeline is re-anchored on every word-boundary event,
///   and its speed adapts to the measured speaking rate.
/// - Mouth shapes within a word are estimated from spelling, not phonemes.
///
/// Every event is tied to an utterance id: events from an older utterance
/// are ignored, so a late callback can't move the mouth of newer speech.
class SpeechAnimationSynchronizer {
  SpeechAnimationSynchronizer({this.leadIn = 0.06, this.tailOut = 0.10});

  /// Estimated silence at the start / end of synthesized audio (seconds).
  final double leadIn;
  final double tailOut;

  /// Longest we extrapolate past the last position report before holding
  /// still (covers a stalled or paused player).
  static const double maxExtrapolation = 0.6;

  int _latestId = -1;
  int? _activeId;
  String? _pendingText;
  int? _pendingId;
  VisemeTimeline? _timeline;
  SpeechSource _source = SpeechSource.cloudAudio;
  bool _scaledToAudio = false;

  double _anchorPos = 0; // timeline seconds at _anchorTime
  double _anchorTime = 0; // controller clock seconds
  double _rate = 1.0; // timeline seconds per real second (device TTS)
  double? _lastBoundaryTime;
  double? _lastBoundaryPos;
  bool _gotTiming = false; // any progress / word boundary for the active utterance
  double _startedAt = 0;

  /// Utterances (over a second long) that ended without any real timing
  /// events, so the mouth ran on the text estimate alone (lip-sync
  /// fallback). For monitoring.
  int untimedUtterances = 0;

  bool get isSpeaking => _activeId != null;
  int? get activeUtterance => _activeId;
  SpeechSource get source => _source;
  VisemeTimeline? get timeline => _timeline;

  /// Handles one event at controller time [now] (seconds).
  SpeechSignal handle(InterviewerSpeechEvent e, double now) {
    final id = e.utteranceId;
    if (id < _latestId) return SpeechSignal.none; // stale
    switch (e) {
      case SpeechRequested(:final text):
        _latestId = id;
        final hadActive = _activeId != null && _activeId != id;
        if (hadActive) _clearActive(); // new speech replaces the old one
        _pendingId = id;
        _pendingText = text;
        return hadActive ? SpeechSignal.ended : SpeechSignal.requested;

      case SpeechStarted(:final text, :final source, :final duration):
        _latestId = id;
        _activeId = id;
        _source = source;
        final t = text.isNotEmpty ? text : (_pendingId == id ? _pendingText ?? '' : '');
        _timeline = VisemeTimeline.fromText(t, seed: id);
        _scaledToAudio = false;
        _rate = 1.0;
        _lastBoundaryTime = null;
        _lastBoundaryPos = null;
        _gotTiming = false;
        _startedAt = now;
        _anchorTime = now;
        _anchorPos = source == SpeechSource.cloudAudio ? -leadIn : 0;
        if (duration != null) _scaleTo(duration);
        _pendingId = null;
        _pendingText = null;
        return SpeechSignal.started;

      case SpeechProgress(:final position, :final duration):
        if (id != _activeId) return SpeechSignal.none;
        if (duration != null && !_scaledToAudio) _scaleTo(duration);
        _gotTiming = true;
        _anchorPos = position.inMicroseconds / 1e6 - leadIn;
        _anchorTime = now;
        return SpeechSignal.none;

      case SpeechWordBoundary(:final start):
        if (id != _activeId) return SpeechSignal.none;
        final tl = _timeline;
        if (tl == null) return SpeechSignal.none;
        final w = tl.wordIndexForChar(start);
        if (w < 0) return SpeechSignal.none;
        final pos = tl.wordStartTime[w];
        final lastT = _lastBoundaryTime, lastP = _lastBoundaryPos;
        if (lastT != null && lastP != null && now - lastT > 0.05 && pos > lastP) {
          final measured = ((pos - lastP) / (now - lastT)).clamp(0.5, 2.0);
          _rate = _rate * 0.6 + measured * 0.4;
        }
        _gotTiming = true;
        _lastBoundaryTime = now;
        _lastBoundaryPos = pos;
        _anchorPos = pos;
        _anchorTime = now;
        return SpeechSignal.none;

      case SpeechEnded():
        if (id == _pendingId) {
          _pendingId = null;
          _pendingText = null;
        }
        if (id != _activeId) return id == _latestId ? SpeechSignal.ended : SpeechSignal.none;
        if (!_gotTiming && !e.interrupted && !e.failed && now - _startedAt > 1.0) untimedUtterances++;
        _clearActive();
        return SpeechSignal.ended;
    }
  }

  void _scaleTo(Duration audio) {
    final tl = _timeline;
    if (tl == null) return;
    final secs = audio.inMicroseconds / 1e6 - leadIn - tailOut;
    if (secs > 0.2) {
      tl.scaleTo(secs);
      _scaledToAudio = true;
    }
  }

  void _clearActive() {
    _activeId = null;
    _timeline = null;
  }

  /// Forgets all speech (e.g. interview ended or renderer restarted).
  void reset() {
    _clearActive();
    _pendingId = null;
    _pendingText = null;
  }

  /// Current position in the timeline (seconds), or null when silent.
  double? playhead(double now) {
    if (_activeId == null || _timeline == null) return null;
    var dt = now - _anchorTime;
    if (dt < 0) dt = 0;
    if (dt > maxExtrapolation) dt = maxExtrapolation;
    return _anchorPos + dt * _rate;
  }

  /// True while audio is actually audible (inside the timeline).
  bool audibleAt(double now) {
    final t = playhead(now);
    final tl = _timeline;
    return t != null && tl != null && t >= 0 && t < tl.duration;
  }

  /// Writes the target mouth pose for time [now] into [out] (no allocation).
  void sample(double now, MouthPose out) {
    final rest = MouthPose.targets[Viseme.rest]!;
    final t = playhead(now);
    final tl = _timeline;
    if (t == null || tl == null || t < 0 || t >= tl.duration) {
      out.setFrom(rest);
      return;
    }
    final i = tl.segmentAt(t);
    if (i < 0) {
      out.setFrom(rest);
      return;
    }
    final a = MouthPose.targets[tl.visemes[i]]!;
    final s0 = tl.starts[i], s1 = tl.segmentEnd(i);
    final p = s1 > s0 ? (t - s0) / (s1 - s0) : 1.0;
    // Coarticulation: ease into the next shape over the last 40 % of a
    // segment, so shapes flow instead of switching.
    if (p > 0.6 && i + 1 < tl.visemes.length) {
      final b = MouthPose.targets[tl.visemes[i + 1]]!;
      out.setLerp(a, b, ((p - 0.6) / 0.4) * 0.5);
    } else {
      out.setFrom(a);
    }
    final emph = tl.emphasis[i];
    out.open = (out.open * emph).clamp(0.0, 1.0);
  }
}
