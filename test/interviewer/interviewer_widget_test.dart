import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interview_call_widgets.dart';
import 'package:interviewai/interviewer/animated_interviewer_view.dart';
import 'package:interviewai/interviewer/interviewer_controller.dart';
import 'package:interviewai/interviewer/interviewer_monitor.dart';
import 'package:interviewai/interviewer/interviewer_pose.dart';
import 'package:interviewai/interviewer/interviewer_renderer.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';
import 'package:interviewai/interviewer/speech_events.dart';
import 'package:interviewai/interviewer/vector/vector_character.dart';
import 'package:interviewai/interviewer/vector/vector_interviewer.dart';

/// Records monitoring calls.
class FakeMonitor implements InterviewerMonitor {
  final nonFatals = <String>[];
  final shown = <String>[];
  final fallbacks = <String>[];
  final selected = <String>[];
  @override
  void nonFatal(String reason, Object error, [StackTrace? stack]) => nonFatals.add(reason);
  @override
  void rendererShown(String renderer, String? characterId) => shown.add('$renderer/$characterId');
  @override
  void fallback(String from, String to, String reason) => fallbacks.add('$from->$to:$reason');
  @override
  void characterSelected(String characterId) => selected.add(characterId);
}

class _FailingRenderer extends InterviewerRenderer {
  @override
  String get kind => 'vector';
  @override
  Future<void> initialize() async => throw InterviewerRendererException('assets missing');
  @override
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame) => const SizedBox();
  @override
  void dispose() {}
}

Future<InterviewerController> _ready(WidgetTester tester, {InterviewerMonitor? monitor}) async {
  final c = InterviewerController(
    renderer: VectorInterviewer(VectorCharacter.lizzy),
    name: 'Lizzy',
    seed: 42,
    monitor: monitor ?? const NoopInterviewerMonitor(),
  );
  await tester.runAsync(() => c.initialize());
  return c;
}

Widget _host(InterviewerController c, {bool reduceMotion = false}) => MediaQuery(
      data: MediaQueryData(size: const Size(360, 640), disableAnimations: reduceMotion),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 360, height: 450, child: AnimatedInterviewerView(controller: c)),
      ),
    );

Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  group('AnimatedInterviewerView', () {
    testWidgets('renders every state with a matching screen-reader label', (tester) async {
      final handle = tester.ensureSemantics();
      final c = await _ready(tester);
      await tester.pumpWidget(_host(c));
      await _frames(tester, 10);
      expect(find.bySemanticsLabel('Interviewer Lizzy, waiting'), findsOneWidget);

      c.onSpeechEvent(const SpeechStarted(1, 'Tell me about yourself.', SpeechSource.cloudAudio,
          duration: Duration(seconds: 2)));
      await _frames(tester, 20);
      expect(find.bySemanticsLabel('Interviewer Lizzy, speaking'), findsOneWidget);

      c.onSpeechEvent(const SpeechEnded(1));
      c.setCandidateTurn(true);
      await _frames(tester, 20);
      expect(find.bySemanticsLabel('Interviewer Lizzy, listening to you'), findsOneWidget);

      c.setCandidateTurn(false);
      await _frames(tester, 20);
      expect(find.bySemanticsLabel('Interviewer Lizzy, thinking'), findsOneWidget);

      c.beginGoodbye();
      await _frames(tester, 60);
      expect(find.bySemanticsLabel('Interviewer Lizzy, saying goodbye'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      c.dispose();
      handle.dispose();
    });

    test('announcements: turn changes only, never over her speech', () {
      expect(AnimatedInterviewerView.announcementFor(InterviewerState.listening, 'Lizzy'),
          'Your turn to answer. Lizzy is listening.');
      expect(AnimatedInterviewerView.announcementFor(InterviewerState.speaking, 'Lizzy'), isNull);
      expect(AnimatedInterviewerView.announcementFor(InterviewerState.idle, 'Lizzy'), isNull);
      expect(AnimatedInterviewerView.announcementFor(InterviewerState.goodbye, 'Lizzy'),
          contains('goodbye'));
    });

    testWidgets('announces the candidate\'s turn to screen readers', (tester) async {
      final announced = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
          SystemChannels.accessibility, (msg) async {
        final data = (msg as Map)['data'] as Map?;
        if (data?['message'] is String) announced.add(data!['message'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, null));
      final c = await _ready(tester);
      await tester.pumpWidget(_host(c));
      c.onSpeechEvent(const SpeechStarted(1, 'Hello.', SpeechSource.cloudAudio));
      c.onSpeechEvent(const SpeechEnded(1));
      c.setCandidateTurn(true);
      await _frames(tester, 2);
      expect(announced, ['Your turn to answer. Lizzy is listening.']);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('reduce motion: still head and body, mouth still speaks', (tester) async {
      final c = await _ready(tester);
      await tester.pumpWidget(_host(c, reduceMotion: true));
      expect(c.reduceMotion, isTrue, reason: 'follows the system setting');
      c.onSpeechEvent(const SpeechStarted(1, 'Welcome to your practice interview today.', SpeechSource.cloudAudio,
          duration: Duration(milliseconds: 2500)));
      var maxOpen = 0.0, maxHead = 0.0, maxBreath = 0.0, maxGaze = 0.0;
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final p = c.pose;
        maxOpen = maxOpen > p.mouth.open ? maxOpen : p.mouth.open;
        final head = p.headYaw.abs() + p.headPitch.abs() + p.headRoll.abs();
        maxHead = maxHead > head ? maxHead : head;
        maxBreath = maxBreath > p.breath ? maxBreath : p.breath;
        maxGaze = maxGaze > p.gazeX.abs() ? maxGaze : p.gazeX.abs();
      }
      expect(maxOpen, greaterThan(0.3), reason: 'lip sync stays on');
      expect(maxHead, 0, reason: 'no head movement');
      expect(maxBreath, 0, reason: 'no breathing');
      expect(maxGaze, lessThan(0.1), reason: 'minimal eye movement');
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('pauses while the app is in the background, resumes after', (tester) async {
      final c = await _ready(tester);
      await tester.pumpWidget(_host(c));
      await _frames(tester, 5);
      var frames = 0;
      c.frame.addListener(() => frames++);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      frames = 0;
      await _frames(tester, 30);
      expect(frames, 0, reason: 'no animation work in the background');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _frames(tester, 30);
      expect(frames, greaterThan(5), reason: 'animates again on resume');
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('disposal: no ticks, listeners or errors after the view and controller go', (tester) async {
      final c = await _ready(tester);
      await tester.pumpWidget(_host(c));
      await _frames(tester, 5);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await _frames(tester, 10);
      expect(tester.takeException(), isNull);
      expect(c.isDisposed, isTrue);
    });

    testWidgets('controller disposed while the view is still up stops the ticker cleanly', (tester) async {
      final c = await _ready(tester);
      await tester.pumpWidget(_host(c));
      await _frames(tester, 3);
      c.dispose();
      await _frames(tester, 5);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Monitoring', () {
    testWidgets('renderer shown is logged with kind and character', (tester) async {
      final m = FakeMonitor();
      final c = await _ready(tester, monitor: m);
      expect(m.shown, ['vector/lizzy']);
      expect(m.nonFatals, isEmpty);
      c.dispose();
    });

    testWidgets('initialisation failure: non-fatal + fallback to voice', (tester) async {
      final m = FakeMonitor();
      final c = InterviewerController(renderer: _FailingRenderer(), name: 'Lizzy', monitor: m);
      final ok = await tester.runAsync(() => c.initialize());
      expect(ok, isFalse);
      expect(c.state.value, InterviewerState.error);
      expect(m.nonFatals, ['renderer_init']);
      expect(m.fallbacks, ['vector->voice:init']);
      expect(m.shown, isEmpty);
      c.dispose();
    });

    testWidgets('lip-sync fallback reported once when audio timing never arrives', (tester) async {
      final m = FakeMonitor();
      final c = await _ready(tester, monitor: m);
      for (var id = 1; id <= 3; id++) {
        c.onSpeechEvent(SpeechStarted(id, 'A question without timing events.', SpeechSource.deviceTts));
        for (var i = 0; i < 90; i++) {
          c.tick(const Duration(milliseconds: 16));
        }
        c.onSpeechEvent(SpeechEnded(id));
      }
      c.onSpeechEvent(const SpeechRequested(4, 'next'));
      expect(m.nonFatals, ['lipsync_fallback']);
      c.dispose();
    });

    testWidgets('timed speech is not a lip-sync fallback', (tester) async {
      final m = FakeMonitor();
      final c = await _ready(tester, monitor: m);
      c.onSpeechEvent(const SpeechStarted(1, 'Timed audio.', SpeechSource.cloudAudio));
      for (var i = 0; i < 90; i++) {
        c.tick(const Duration(milliseconds: 16));
        if (i % 10 == 0) c.onSpeechEvent(SpeechProgress(1, Duration(milliseconds: i * 16)));
      }
      c.onSpeechEvent(const SpeechEnded(1));
      c.onSpeechEvent(const SpeechRequested(2, 'next'));
      expect(m.nonFatals, isEmpty);
      c.dispose();
    });
  });

  group('Call screen captions and controls', () {
    Widget harness({double textScale = 1}) {
      var captions = true;
      return MediaQuery(
        data: MediaQueryData(size: const Size(360, 640), textScaler: TextScaler.linear(textScale)),
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: StatefulBuilder(
              builder: (context, setState) => Column(children: [
                const Spacer(),
                if (captions)
                  const Padding(
                    padding: EdgeInsets.only(left: 12, right: 120),
                    child: InterviewCaptionBox(
                      speaker: 'Lizzy',
                      text: 'Tell me about a time you worked in a team to solve a difficult problem.',
                      yourTurn: false),
                  ),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  const CallControlButton(
                      icon: Icons.mic_none_rounded, background: Colors.grey, foreground: Colors.white,
                      label: 'Mic', onTap: null),
                  CallControlButton(
                      icon: Icons.closed_caption_rounded,
                      background: Colors.amber,
                      foreground: Colors.black,
                      label: 'Captions',
                      toggled: captions,
                      onTap: () => setState(() => captions = !captions)),
                  CallControlButton(
                      icon: Icons.call_end_rounded, background: Colors.red, foreground: Colors.white,
                      label: 'Leave', wide: true, onTap: () {}),
                ]),
              ]),
            ),
          ),
        ),
      );
    }

    testWidgets('captions toggle shows and hides captions, announced as a switch', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(harness());
      expect(find.byType(InterviewCaptionBox), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Lizzy: Tell me about')), findsOneWidget);
      expect(
          tester.getSemantics(find.bySemanticsLabel('Captions')),
          matchesSemantics(
              label: 'Captions', isButton: true, hasToggledState: true, isToggled: true,
              hasEnabledState: true, isEnabled: true, hasTapAction: true));

      await tester.tap(find.bySemanticsLabel('Captions'));
      await tester.pump();
      expect(find.byType(InterviewCaptionBox), findsNothing);
      expect(tester.getSemantics(find.bySemanticsLabel('Captions')), matchesSemantics(label: 'Captions', isButton: true, hasToggledState: true, isToggled: false, hasEnabledState: true, isEnabled: true, hasTapAction: true));

      await tester.tap(find.bySemanticsLabel('Captions'));
      await tester.pump();
      expect(find.byType(InterviewCaptionBox), findsOneWidget);
      handle.dispose();
    });

    testWidgets('call controls are at least 48x48 dp', (tester) async {
      await tester.pumpWidget(harness());
      for (final b in tester.widgetList<CallControlButton>(find.byType(CallControlButton))) {
        final size = tester.getSize(find.byWidget(b));
        expect(size.width, greaterThanOrEqualTo(48), reason: b.label);
        expect(size.height, greaterThanOrEqualTo(48), reason: b.label);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    });

    testWidgets('captions are high contrast', (tester) async {
      await tester.pumpWidget(harness());
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    });

    for (final scale in [1.0, 1.5, 2.0, 3.0]) {
      testWidgets('no overflow at ${scale}x text on a 360dp phone', (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(harness(textScale: scale));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
