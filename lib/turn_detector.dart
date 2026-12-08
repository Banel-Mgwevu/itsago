/// Works out when someone has finished answering, from the mic level -
/// the way a real interviewer notices you've finished and moves on.
///
/// * The "voice" threshold adapts to the room, so steady background noise
///   (a fan, traffic, a taxi rank) doesn't count as talking.
/// * Once they've actually said something, a few seconds of quiet ends
///   the turn - a bit longer while the answer is still short, because
///   people pause to think early on.
/// * The last part of that quiet is a "wrapping up" phase the UI can show;
///   talking again cancels it.
/// * If they never say anything, the turn ends after [noAnswerGiveUpMs].
///
/// Pure logic with no timers, so it can be unit tested: feed it mic
/// levels with [onLevel] and poll it with [tick].
class TurnDetector {
  TurnDetector({
    this.sampleMs = 300,
    this.minAnswerVoiceMs = 1500,
    this.endQuietShortMs = 3600,
    this.endQuietLongMs = 2600,
    this.longAnswerVoiceMs = 12000,
    this.wrapUpMs = 1600,
    this.noAnswerGiveUpMs = 25000,
  });

  /// How often the recorder reports a level.
  final int sampleMs;
  /// Speech needed before quiet can end the turn.
  final int minAnswerVoiceMs;
  /// Quiet that ends the turn while the answer is short / once it's long.
  final int endQuietShortMs;
  final int endQuietLongMs;
  final int longAnswerVoiceMs;
  /// The final part of the quiet shown as "wrapping up".
  final int wrapUpMs;
  /// Never spoke - give up after this long.
  final int noAnswerGiveUpMs;

  double _floor = -50;
  bool _seeded = false;
  int _startMs = 0;
  int _lastVoiceMs = 0;
  int _voicedMs = 0;

  int get voicedMs => _voicedMs;
  bool get heardVoice => _lastVoiceMs > 0;

  void reset(int nowMs) {
    _floor = -50;
    _seeded = false;
    _startMs = nowMs;
    _lastVoiceMs = 0;
    _voicedMs = 0;
  }

  /// A mic level in dBFS. Returns true if it counted as speech.
  bool onLevel(double db, int nowMs) {
    final level = db.clamp(-70.0, 0.0).toDouble();
    if (!_seeded) {
      // The interviewer has just finished and they haven't started yet:
      // this first reading is the room's level.
      _seeded = true;
      _floor = level;
      return false;
    }
    final threshold = (_floor + 10).clamp(-42.0, -22.0);
    // Falls quickly to quiet moments, rises ~2 dB/s: follows steady noise
    // but not speech, which keeps dipping between words.
    _floor = level < _floor ? level : _floor + 0.6;
    if (level > threshold) {
      _lastVoiceMs = nowMs;
      _voicedMs += sampleMs;
      return true;
    }
    return false;
  }

  /// Time stood still (e.g. the exit dialog was open) - don't count it as
  /// silence.
  void hold(int nowMs) {
    if (_lastVoiceMs > 0) _lastVoiceMs = nowMs;
    _startMs = nowMs;
  }

  TurnStatus tick(int nowMs) {
    final quietMs = nowMs - (_lastVoiceMs > 0 ? _lastVoiceMs : _startMs);
    final speaking = _lastVoiceMs > 0 && quietMs < 700;
    if (_voicedMs >= minAnswerVoiceMs) {
      final needed = _voicedMs >= longAnswerVoiceMs ? endQuietLongMs : endQuietShortMs;
      if (quietMs >= needed) {
        return TurnStatus(speaking: false, end: TurnEnd.answered, quietMs: quietMs);
      }
      final graceFrom = needed - wrapUpMs;
      if (quietMs >= graceFrom) {
        final left = ((needed - quietMs) / 1000).ceil();
        return TurnStatus(
          speaking: speaking,
          wrapUp: ((quietMs - graceFrom) / wrapUpMs).clamp(0.0, 1.0).toDouble(),
          secondsLeft: left < 1 ? 1 : left,
          quietMs: quietMs);
      }
      return TurnStatus(speaking: speaking, quietMs: quietMs);
    }
    if (quietMs >= noAnswerGiveUpMs) {
      return TurnStatus(speaking: false, end: TurnEnd.noAnswer, quietMs: quietMs);
    }
    return TurnStatus(speaking: speaking, quietMs: quietMs);
  }
}

enum TurnEnd { none, answered, noAnswer }

class TurnStatus {
  const TurnStatus({
    required this.speaking,
    this.wrapUp = 0,
    this.secondsLeft = 0,
    this.end = TurnEnd.none,
    this.quietMs = 0,
  });

  /// Talking right now (for the live "speaking" ring).
  final bool speaking;
  /// 0..1 through the "wrapping up" phase (0 = not wrapping up).
  final double wrapUp;
  /// Seconds until the turn ends while wrapping up.
  final int secondsLeft;
  final TurnEnd end;
  final int quietMs;
}
