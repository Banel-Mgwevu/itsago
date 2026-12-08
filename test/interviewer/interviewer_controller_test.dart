import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/interviewer_behavior.dart';
import 'package:interviewai/interviewer/interviewer_controller.dart';
import 'package:interviewai/interviewer/interviewer_pose.dart';
import 'package:interviewai/interviewer/interviewer_renderer.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';
import 'package:interviewai/interviewer/speech_events.dart';

/// Renderer double: records lifecycle calls, can fail on demand.
class FakeRenderer extends InterviewerRenderer {
  FakeRenderer({this.failInit = false, this.hang = false});
  final bool failInit;
  final bool hang;
  int initCalls = 0, disposeCalls = 0;
  final states = <InterviewerState>[];

  @override
  String get kind => 'fake';

  @override
  Future<void> initialize() async {
    initCalls++;
    if (hang) await Completer<void>().future;
    if (failInit) throw InterviewerRendererException('broken pack');
  }

  @override
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame) => const SizedBox();

  @override
  void onStateChanged(InterviewerState state) => states.add(state);

  @override
  void dispose() => disposeCalls++;
}

const _frame = Duration(microseconds: 16667);
void _advance(InterviewerController c, double seconds) {
  for (var i = 0; i < (seconds * 60).round(); i++) {
    c.tick(_frame);
  }
}

void main() {
  group('InterviewerController', () {
    test('initialize: connecting -> idle', () async {
      final r = FakeRenderer();
      final c = InterviewerController(renderer: r, name: 'Lizzy');
      expect(c.state.value, InterviewerState.connecting);
      expect(await c.initialize(), isTrue);
      expect(c.state.value, InterviewerState.idle);
      c.dispose();
      expect(r.disposeCalls, 1);
    });

    test('renderer init failure -> error, failure reported, resources freed', () async {
      final r = FakeRenderer(failInit: true);
      final c = InterviewerController(renderer: r, name: 'Lizzy');
      expect(await c.initialize(), isFalse);
      expect(c.state.value, InterviewerState.error);
      expect(c.failure.value?.reason, 'init');
      expect(r.disposeCalls, 1);
      c.dispose(); // safe after failure
    });

    test('renderer init timeout -> error', () async {
      final c = InterviewerController(renderer: FakeRenderer(hang: true), name: 'Lizzy');
      expect(await c.initialize(timeout: const Duration(milliseconds: 20)), isFalse);
      expect(c.failure.value?.reason, 'timeout');
      c.dispose();
    });

    test('only the first failure counts', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy');
      await c.initialize();
      c.reportFailure('render', StateError('a'));
      c.reportFailure('render', StateError('b'));
      expect((c.failure.value!.error as StateError).message, 'a');
      c.dispose();
    });

    test('render failure reported by the renderer reaches the controller', () async {
      final r = FakeRenderer();
      final c = InterviewerController(renderer: r, name: 'Lizzy');
      await c.initialize();
      r.onFailure!(StateError('decode'), null);
      expect(c.failure.value?.reason, 'render');
      expect(c.state.value, InterviewerState.error);
      c.dispose();
    });

    test('full interview cycle drives the expected states', () async {
      final events = StreamController<InterviewerSpeechEvent>(sync: true);
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy', seed: 1);
      c.attachSpeech(events.stream);
      await c.initialize();

      events.add(const SpeechRequested(1, 'Hi there. Tell me about yourself.'));
      expect(c.state.value, InterviewerState.idle, reason: 'the greeting is not a thinking moment');
      events.add(const SpeechStarted(1, 'Hi there. Tell me about yourself.', SpeechSource.cloudAudio));
      expect(c.state.value, InterviewerState.speaking);
      expect(c.speaking.value, isTrue);
      events.add(const SpeechEnded(1));
      expect(c.state.value, InterviewerState.idle);
      expect(c.speaking.value, isFalse);

      c.setCandidateTurn(true);
      expect(c.state.value, InterviewerState.listening);
      c.setCandidateTurn(false);
      expect(c.state.value, InterviewerState.thinking);

      events.add(const SpeechRequested(2, 'Thanks. Next question.'));
      expect(c.state.value, InterviewerState.thinking);
      events.add(const SpeechStarted(2, 'Thanks. Next question.', SpeechSource.cloudAudio));
      expect(c.state.value, InterviewerState.speaking);
      events.add(const SpeechEnded(2));

      c.beginGoodbye();
      expect(c.state.value, InterviewerState.goodbye);
      // Goodbye is terminal; later cues don't leave it.
      c.setCandidateTurn(true);
      expect(c.state.value, InterviewerState.goodbye);
      await events.close();
      c.dispose();
    });

    test('interjection while listening returns to listening', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy');
      await c.initialize();
      c.setCandidateTurn(true);
      c.onSpeechEvent(const SpeechStarted(5, 'Please move into view.', SpeechSource.cloudAudio));
      expect(c.state.value, InterviewerState.speaking);
      c.onSpeechEvent(const SpeechEnded(5));
      expect(c.state.value, InterviewerState.listening);
      c.dispose();
    });

    test('thinking never gets stuck if speech never comes', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy');
      await c.initialize();
      c.setCandidateTurn(true);
      c.setCandidateTurn(false);
      expect(c.state.value, InterviewerState.thinking);
      _advance(c, InterviewerController.maxThinking + 0.5);
      expect(c.state.value, InterviewerState.idle);
      c.dispose();
    });

    test('mouth never moves while listening, thinking or idle', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy', seed: 3);
      await c.initialize();
      var maxOpen = 0.0;
      void watch(double secs) {
        for (var i = 0; i < (secs * 60).round(); i++) {
          c.tick(_frame);
          if (c.pose.mouth.open > maxOpen) maxOpen = c.pose.mouth.open;
        }
      }

      watch(3); // idle
      c.setCandidateTurn(true);
      watch(15); // listening, with nods
      c.setCandidateTurn(false);
      watch(3); // thinking
      expect(maxOpen, lessThan(0.001));
      c.dispose();
    });

    test('mouth moves while speaking and settles after speech ends', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy', seed: 3);
      await c.initialize();
      c.onSpeechEvent(const SpeechStarted(1, 'Welcome to your interview today.', SpeechSource.cloudAudio,
          duration: Duration(milliseconds: 2400)));
      var maxOpen = 0.0;
      for (var i = 0; i < 120; i++) {
        c.tick(_frame);
        if (c.pose.mouth.open > maxOpen) maxOpen = c.pose.mouth.open;
      }
      expect(maxOpen, greaterThan(0.3));
      c.onSpeechEvent(const SpeechEnded(1));
      _advance(c, 0.1); // within ~100 ms the mouth is shut
      expect(c.pose.mouth.open, lessThan(0.05));
      c.dispose();
    });

    test('no state updates or ticks after dispose', () async {
      final events = StreamController<InterviewerSpeechEvent>.broadcast(sync: true);
      final r = FakeRenderer();
      final c = InterviewerController(renderer: r, name: 'Lizzy');
      c.attachSpeech(events.stream);
      await c.initialize();
      c.dispose();
      expect(events.hasListener, isFalse, reason: 'speech subscription cancelled');
      c.tick(_frame);
      c.setCandidateTurn(true);
      c.beginGoodbye();
      c.onSpeechEvent(const SpeechStarted(1, 'x', SpeechSource.cloudAudio));
      expect(c.isDisposed, isTrue);
      expect(r.disposeCalls, 1);
      c.dispose(); // idempotent
      expect(r.disposeCalls, 1);
      await events.close();
    });

    test('initialize after dispose returns false', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy')..dispose();
      expect(await c.initialize(), isFalse);
    });

    test('frames are throttled while idle and every frame while speaking', () async {
      final c = InterviewerController(renderer: FakeRenderer(), name: 'Lizzy', seed: 9, reduceMotion: true);
      await c.initialize();
      _advance(c, 2); // let the welcome transition finish
      var fires = 0;
      c.frame.addListener(() => fires++);
      for (var i = 0; i < 60; i++) {
        c.tick(_frame);
      }
      final idleFires = fires;
      expect(idleFires, lessThanOrEqualTo(40), reason: 'about 30 fps while idle');
      fires = 0;
      c.onSpeechEvent(const SpeechStarted(1, 'Hello and welcome.', SpeechSource.cloudAudio,
          duration: Duration(seconds: 2)));
      for (var i = 0; i < 60; i++) {
        c.tick(_frame);
      }
      expect(fires, greaterThan(50), reason: 'full rate while talking');
      c.dispose();
    });
  });

  group('InterviewerBehavior', () {
    InterviewerPose run(int seed, {bool reduceMotion = false, InterviewerState state = InterviewerState.idle}) {
      final b = InterviewerBehavior(seed: seed, reduceMotion: reduceMotion);
      final p = InterviewerPose()..state = state;
      for (var i = 0; i < 600; i++) {
        b.tick(1 / 60, p);
      }
      return p;
    }

    test('deterministic for the same seed', () {
      final a = run(7), b = run(7);
      expect(a.headYaw, b.headYaw);
      expect(a.gazeX, b.gazeX);
      expect(a.blink, b.blink);
      expect(a.smile, b.smile);
    });

    test('different seeds give different motion', () {
      expect(run(1).headYaw, isNot(run(2).headYaw));
    });

    test('blinks happen every 3-6 s while idle', () {
      final b = InterviewerBehavior(seed: 4);
      final p = InterviewerPose()..state = InterviewerState.idle;
      final blinkStarts = <double>[];
      var wasClosed = false;
      for (var i = 0; i < 60 * 60; i++) {
        b.tick(1 / 60, p);
        final closed = p.blink > 0.5;
        if (closed && !wasClosed) blinkStarts.add(i / 60);
        wasClosed = closed;
      }
      // ~10-20 blinks a minute (double blinks add a few).
      expect(blinkStarts.length, inInclusiveRange(9, 26));
    });

    test('reduce motion: no breathing or head movement, few blinks', () {
      final p = run(5, reduceMotion: true);
      expect(p.breath, 0);
      expect(p.headYaw, 0);
      expect(p.headPitch, 0);
      expect(p.headRoll, 0);
    });

    test('listening tilts the head and nods occasionally', () {
      final b = InterviewerBehavior(seed: 2);
      final p = InterviewerPose()..state = InterviewerState.listening;
      var maxPitch = 0.0;
      var rollSum = 0.0;
      for (var i = 0; i < 60 * 30; i++) {
        b.tick(1 / 60, p);
        if (p.headPitch > maxPitch) maxPitch = p.headPitch;
        rollSum += p.headRoll;
      }
      expect(rollSum / (60 * 30), greaterThan(0.03), reason: 'attentive head tilt');
      expect(maxPitch, greaterThan(0.05), reason: 'at least one nod in 30 s');
    });

    test('pressure style smiles less than friendly', () {
      InterviewerPose styled(InterviewerStyle s) {
        final b = InterviewerBehavior(seed: 1);
        final p = InterviewerPose()
          ..state = InterviewerState.listening
          ..style = s;
        for (var i = 0; i < 300; i++) {
          b.tick(1 / 60, p);
        }
        return p;
      }

      final friendly = styled(InterviewerStyle.friendly);
      final pressure = styled(InterviewerStyle.pressure);
      expect(friendly.smile, greaterThan(pressure.smile + 0.2));
      expect(pressure.browFurrow, greaterThan(friendly.browFurrow));
    });
  });
}
