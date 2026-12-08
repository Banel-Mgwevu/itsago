import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/turn_detector.dart';

/// Simulates the recorder (a level every 300 ms) and the 250 ms poll.
class _Sim {
  _Sim(this.d) { d.reset(0); }
  final TurnDetector d;
  int now = 0;
  final List<TurnStatus> log = [];

  /// Plays [ms] of audio at [db], polling as the app does. Returns the
  /// first status that ends the turn, or null.
  TurnStatus? play(double db, int ms) {
    final end = now + ms;
    int nextLevel = now, nextTick = now;
    while (now < end) {
      if (now >= nextLevel) { d.onLevel(db, now); nextLevel += 300; }
      if (now >= nextTick) {
        final st = d.tick(now);
        log.add(st);
        if (st.end != TurnEnd.none) return st;
        nextTick += 250;
      }
      now += 50;
    }
    return null;
  }
}

void main() {
  const quiet = -55.0, talk = -22.0;

  test('moves on a few seconds after they stop answering', () {
    final s = _Sim(TurnDetector());
    expect(s.play(quiet, 1000), isNull); // getting ready
    expect(s.play(talk, 6000), isNull);  // answering
    final startQuiet = s.now;
    final end = s.play(quiet, 10000);
    expect(end?.end, TurnEnd.answered);
    final waited = s.now - startQuiet;
    expect(waited, greaterThan(3000));
    expect(waited, lessThan(4500));
  });

  test('long answers move on sooner after the pause', () {
    final s = _Sim(TurnDetector());
    s.play(quiet, 600);
    s.play(talk, 20000);
    final startQuiet = s.now;
    expect(s.play(quiet, 10000)?.end, TurnEnd.answered);
    expect(s.now - startQuiet, lessThan(3500));
  });

  test('shows "wrapping up" before moving on, and talking cancels it', () {
    final s = _Sim(TurnDetector());
    s.play(quiet, 600);
    s.play(talk, 5000);
    // Pause long enough to start wrapping up, but not to end.
    expect(s.play(quiet, 2600), isNull);
    expect(s.log.last.wrapUp, greaterThan(0));
    // They carry on talking - no longer wrapping up, turn continues.
    expect(s.play(talk, 2000), isNull);
    expect(s.log.last.wrapUp, 0);
    expect(s.log.last.speaking, isTrue);
  });

  test('a short thinking pause does not end the answer', () {
    final s = _Sim(TurnDetector());
    s.play(quiet, 600);
    s.play(talk, 4000);
    expect(s.play(quiet, 1800), isNull);
    expect(s.play(talk, 4000), isNull);
  });

  test('steady background noise is not mistaken for an answer', () {
    final s = _Sim(TurnDetector());
    // A noisy room (taxi rank) and they say nothing for 20 s.
    expect(s.play(-30, 20000), isNull);
    expect(s.d.voicedMs, lessThan(1500));
    // Then they answer over the noise and stop.
    expect(s.play(-12, 6000), isNull);
    expect(s.play(-30, 8000)?.end, TurnEnd.answered);
  });

  test('gives up after 25 s if they never say anything', () {
    final s = _Sim(TurnDetector());
    expect(s.play(quiet, 24000), isNull);
    expect(s.play(quiet, 2000)?.end, TurnEnd.noAnswer);
  });

  test('time with the exit dialog open is not counted as silence', () {
    final s = _Sim(TurnDetector());
    s.play(quiet, 600);
    s.play(talk, 5000);
    s.now += 30000; // dialog open
    s.d.hold(s.now);
    expect(s.play(quiet, 2000), isNull);
  });
}
