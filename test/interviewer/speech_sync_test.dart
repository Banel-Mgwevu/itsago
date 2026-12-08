import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/speech_animation_synchronizer.dart';
import 'package:interviewai/interviewer/speech_events.dart';
import 'package:interviewai/interviewer/viseme.dart';

void main() {
  group('VisemeTimeline', () {
    test('maps common sounds to the expected categories', () {
      List<Viseme> v(String w) =>
          VisemeTimeline.fromText(w).visemes.where((x) => x != Viseme.rest).toList();
      expect(v('map'), [Viseme.mbp, Viseme.ai, Viseme.mbp]);
      expect(v('the'), [Viseme.th]); // silent final e is dropped only for longer words
      expect(v('five'), [Viseme.fv, Viseme.ai, Viseme.fv]);
      expect(v('shoe').first, Viseme.chj);
      expect(v('food'), [Viseme.fv, Viseme.u, Viseme.l]);
      expect(v('so'), [Viseme.sz, Viseme.o]);
      expect(v('we'), [Viseme.rw, Viseme.e]);
      expect(v('lead').first, Viseme.l);
    });

    test('punctuation creates pauses and the timeline ends at rest', () {
      final t = VisemeTimeline.fromText('Hello, there.');
      expect(t.visemes.last, Viseme.rest);
      // A comma pause is a long rest segment in the middle.
      var longestRest = 0.0;
      for (var i = 0; i < t.visemes.length; i++) {
        if (t.visemes[i] == Viseme.rest) {
          longestRest = longestRest < t.segmentEnd(i) - t.starts[i] ? t.segmentEnd(i) - t.starts[i] : longestRest;
        }
      }
      expect(longestRest, greaterThanOrEqualTo(VisemeTimeline.commaPause - 1e-9));
    });

    test('scaleTo stretches the timeline to the real audio length', () {
      final t = VisemeTimeline.fromText('Tell me about yourself.');
      t.scaleTo(3.0);
      expect(t.duration, closeTo(3.0, 1e-9));
      expect(t.starts.first, 0);
      expect(t.starts.last, lessThan(3.0));
      t.scaleTo(3.0); // idempotent
      expect(t.duration, closeTo(3.0, 1e-9));
    });

    test('word offsets point at the words in the text', () {
      const text = 'Why do you want this job?';
      final t = VisemeTimeline.fromText(text);
      expect(t.wordCharStart.length, 6);
      expect(text.substring(t.wordCharStart[3]).startsWith('want'), isTrue);
      expect(t.wordIndexForChar(text.indexOf('job')), 5);
    });

    test('empty text gives an empty timeline', () {
      expect(VisemeTimeline.fromText('').isEmpty, isTrue);
    });

    test('nearestViseme recovers each target shape', () {
      for (final e in MouthPose.targets.entries) {
        final p = MouthPose()..setFrom(e.value);
        expect(p.nearestViseme(), e.key, reason: e.key.name);
      }
    });
  });

  group('SpeechAnimationSynchronizer', () {
    const text = 'Tell me about a time you solved a problem.';
    late SpeechAnimationSynchronizer s;
    final mouth = MouthPose();

    setUp(() => s = SpeechAnimationSynchronizer());

    test('mouth rests when there is no speech', () {
      s.sample(1.0, mouth);
      expect(mouth.open, 0);
      expect(s.isSpeaking, isFalse);
    });

    test('request alone does not move the mouth', () {
      expect(s.handle(const SpeechRequested(1, text), 0), SpeechSignal.requested);
      s.sample(0.5, mouth);
      expect(mouth.open, 0);
      expect(s.isSpeaking, isFalse);
    });

    test('start -> mouth moves during speech, rests after end', () {
      s.handle(const SpeechRequested(1, text), 0);
      expect(s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio, duration: Duration(seconds: 3)), 0),
          SpeechSignal.started);
      var maxOpen = 0.0;
      for (var t = 0.0; t < 2.8; t += 0.02) {
        s.sample(t, mouth);
        if (mouth.open > maxOpen) maxOpen = mouth.open;
      }
      expect(maxOpen, greaterThan(0.4));
      expect(s.handle(const SpeechEnded(1), 3.0), SpeechSignal.ended);
      s.sample(3.01, mouth);
      expect(mouth.open, 0);
      expect(s.isSpeaking, isFalse);
    });

    test('lead-in silence keeps the mouth closed for the first frames', () {
      s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio, duration: Duration(seconds: 3)), 0);
      s.sample(0.02, mouth);
      expect(mouth.open, 0);
    });

    test('mouth closes after the timeline ends even if the end event is late', () {
      s.handle(const SpeechStarted(1, 'Hi.', SpeechSource.cloudAudio, duration: Duration(milliseconds: 600)), 0);
      s.handle(const SpeechProgress(1, Duration(milliseconds: 590)), 0.59);
      s.sample(0.6, mouth);
      expect(mouth.open, 0);
      expect(s.audibleAt(0.6), isFalse);
    });

    test('playback position drives the playhead', () {
      s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio, duration: Duration(seconds: 3)), 0);
      s.handle(const SpeechProgress(1, Duration(milliseconds: 1500)), 10.0);
      expect(s.playhead(10.0), closeTo(1.5 - s.leadIn, 1e-9));
      expect(s.playhead(10.1), closeTo(1.6 - s.leadIn, 1e-9));
      // A stalled player: extrapolation is capped.
      expect(s.playhead(20.0), closeTo(1.5 - s.leadIn + SpeechAnimationSynchronizer.maxExtrapolation, 1e-9));
    });

    test('stale events from an older utterance are ignored', () {
      s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio), 0);
      s.handle(const SpeechRequested(2, 'Next question.'), 1.0); // replaces 1
      expect(s.isSpeaking, isFalse);
      s.handle(const SpeechStarted(2, 'Next question.', SpeechSource.cloudAudio), 1.1);
      expect(s.activeUtterance, 2);
      expect(s.handle(const SpeechProgress(1, Duration(seconds: 2)), 1.2), SpeechSignal.none);
      expect(s.handle(const SpeechEnded(1), 1.3), SpeechSignal.none);
      expect(s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio), 1.4), SpeechSignal.none);
      expect(s.activeUtterance, 2);
    });

    test('interruption ends speech immediately', () {
      s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio), 0);
      expect(s.handle(const SpeechEnded(1, interrupted: true), 0.3), SpeechSignal.ended);
      s.sample(0.31, mouth);
      expect(mouth.open, 0);
    });

    test('a failed request without audio still signals the end', () {
      s.handle(const SpeechRequested(1, text), 0);
      expect(s.handle(const SpeechEnded(1, failed: true), 0.5), SpeechSignal.ended);
    });

    test('device TTS word boundaries re-anchor the playhead', () {
      const t = 'Why do you want this job?';
      s.handle(const SpeechStarted(1, t, SpeechSource.deviceTts), 0);
      final tl = s.timeline!;
      final jobStart = tl.wordStartTime[5];
      s.handle(SpeechWordBoundary(1, t.indexOf('job'), t.indexOf('job') + 3), 5.0);
      expect(s.playhead(5.0), closeTo(jobStart, 1e-9));
    });

    test('reset forgets everything', () {
      s.handle(const SpeechStarted(1, text, SpeechSource.cloudAudio), 0);
      s.reset();
      expect(s.isSpeaking, isFalse);
      s.sample(0.5, mouth);
      expect(mouth.open, 0);
    });
  });
}
