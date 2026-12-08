import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/animated_interviewer_view.dart';
import 'package:interviewai/interviewer/character_picker_screen.dart';
import 'package:interviewai/interviewer/fallback_renderer.dart';
import 'package:interviewai/interviewer/interviewer_characters.dart';
import 'package:interviewai/interviewer/interviewer_controller.dart';
import 'package:interviewai/interviewer/interviewer_factory.dart';
import 'package:interviewai/interviewer/interviewer_flags.dart';
import 'package:interviewai/interviewer/interviewer_pose.dart';
import 'package:interviewai/interviewer/interviewer_renderer.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';
import 'package:interviewai/interviewer/speech_events.dart';
import 'package:interviewai/interviewer/sprite/character_manifest.dart';
import 'package:interviewai/interviewer/sprite/character_pack_loader.dart';
import 'package:interviewai/interviewer/sprite/sprite_interviewer.dart';
import 'package:interviewai/interviewer/viseme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sprite_test_support.dart';

/// A second, release-flagged copy of the placeholder art, so switching and
/// discovery can be tested with "real" (non-placeholder) packs.
MemoryBundle _twoPacks() {
  final b = placeholderBundle();
  for (final id in ['amara', 'thabo']) {
    b.clonePack(placeholderPath, id);
    final p = 'assets/interviewers/$id/';
    b.setManifest(p, b.manifestOf(p)
      ..['placeholder'] = false
      ..['name'] = id == 'amara' ? 'Amara' : 'Thabo');
  }
  return b;
}

InterviewerFlags _flags(String renderer) =>
    InterviewerFlags(source: MapFlagSource({InterviewerFlags.rendererKey: renderer}));

class _Broken extends InterviewerRenderer {
  int disposed = 0;
  @override
  String get kind => 'broken';
  @override
  Future<void> initialize() async => throw InterviewerRendererException('nope');
  @override
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame) => const SizedBox();
  @override
  void dispose() => disposed++;
}

class _Ok extends _Broken {
  @override
  String get kind => 'ok';
  @override
  String? get characterName => 'Okay';
  @override
  Future<void> initialize() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('CharacterPackLoader', () {
    testWidgets('discovers packs, hides placeholders unless asked', (tester) async {
      final b = _twoPacks();
      await tester.runAsync(() async {
        final release = await b.loader().discover();
        expect(release.map((p) => p.id), ['amara', 'thabo']);
        final all = await b.loader().discover(includePlaceholders: true);
        expect(all.map((p) => p.id), containsAll(['amara', 'thabo', 'placeholder_kit']));
      });
    });

    testWidgets('loads the placeholder pack end to end', (tester) async {
      await tester.runAsync(() async {
        final loader = placeholderBundle().loader();
        final info = (await loader.discover(includePlaceholders: true)).single;
        final pack = await loader.load(info);
        expect(pack.totalBytes, lessThan(CharacterManifest.maxPackBytes));
        for (final v in Viseme.values) {
          expect(pack.image(info.manifest.visemes[v]!).width, 60);
        }
        pack.dispose();
        expect(pack.isDisposed, isTrue);
      });
    });

    testWidgets('skips packs with bad JSON, invalid manifests or mismatched ids', (tester) async {
      final b = _twoPacks();
      b.files['assets/interviewers/amara/character.json'] = Uint8List.fromList('{not json'.codeUnits);
      b.setManifest('assets/interviewers/thabo/', b.manifestOf('assets/interviewers/thabo/')..['id'] = 'someone_else');
      b.clonePack(placeholderPath, 'nolayers');
      b.setManifest('assets/interviewers/nolayers/', b.manifestOf('assets/interviewers/nolayers/')
        ..remove('layers')
        ..['placeholder'] = false);
      await tester.runAsync(() async {
        expect(await b.loader().discover(), isEmpty);
      });
    });

    testWidgets('missing image -> CharacterPackException naming it', (tester) async {
      final b = placeholderBundle()..files.remove('${placeholderPath}mouth_th.png');
      await tester.runAsync(() async {
        final loader = b.loader();
        final info = (await loader.discover(includePlaceholders: true)).single;
        await expectLater(
            loader.load(info),
            throwsA(isA<CharacterPackException>()
                .having((e) => e.details.join(), 'details', contains('mouth_th.png'))));
      });
    });

    testWidgets('wrong dimensions -> CharacterPackException', (tester) async {
      final b = placeholderBundle();
      // A 270x338 body image used where a 60x40 mouth is expected.
      b.files['${placeholderPath}mouth_ai.png'] = b.files['${placeholderPath}body.png']!;
      await tester.runAsync(() async {
        final loader = b.loader();
        final info = (await loader.discover(includePlaceholders: true)).single;
        await expectLater(
            loader.load(info),
            throwsA(isA<CharacterPackException>()
                .having((e) => e.details.join(), 'details', contains('expected 60x40'))));
      });
    });

    testWidgets('corrupt image -> CharacterPackException', (tester) async {
      final b = placeholderBundle();
      b.files['${placeholderPath}head.png'] = Uint8List.fromList(List.filled(64, 7));
      await tester.runAsync(() async {
        final loader = b.loader();
        final info = (await loader.discover(includePlaceholders: true)).single;
        await expectLater(loader.load(info), throwsA(isA<CharacterPackException>()));
      });
    });

    testWidgets('pack over 4 MB -> CharacterPackException', (tester) async {
      final b = placeholderBundle();
      b.files['${placeholderPath}background.png'] = Uint8List(CharacterManifest.maxPackBytes + 1);
      await tester.runAsync(() async {
        final loader = b.loader();
        final info = (await loader.discover(includePlaceholders: true)).single;
        await expectLater(
            loader.load(info),
            throwsA(isA<CharacterPackException>().having((e) => e.message, 'message', contains('4 MB'))));
      });
    });

    testWidgets('asset listing failure -> no packs, no throw', (tester) async {
      final loader = CharacterPackLoader(bundle: placeholderBundle(), listAssets: () async => throw StateError('x'));
      await tester.runAsync(() async => expect(await loader.discover(), isEmpty));
    });
  });

  group('SpriteInterviewer', () {
    test('eye frames follow the lid', () {
      final m = CharacterManifest.parse(placeholderBundle().manifestOf(placeholderPath)).manifest!;
      expect(SpriteInterviewer.eyeFrame(m, 0), 'eyes_open.png');
      expect(SpriteInterviewer.eyeFrame(m, 0.19), 'eyes_open.png');
      expect(SpriteInterviewer.eyeFrame(m, 0.4), 'eyes_half.png');
      expect(SpriteInterviewer.eyeFrame(m, 1), 'eyes_closed.png');
    });

    testWidgets('no packs -> initialize throws InterviewerRendererException', (tester) async {
      final r = SpriteInterviewer(loader: MemoryBundle({}).loader());
      await tester.runAsync(() async {
        await expectLater(r.initialize(), throwsA(isA<InterviewerRendererException>()));
      });
      r.dispose();
    });

    testWidgets('placeholder pack is refused unless allowed', (tester) async {
      final r = SpriteInterviewer(loader: placeholderBundle().loader());
      await tester.runAsync(() async {
        await expectLater(r.initialize(), throwsA(isA<InterviewerRendererException>()));
      });
    });

    testWidgets('preferred pack is used when installed, else the first', (tester) async {
      await tester.runAsync(() async {
        final a = SpriteInterviewer(loader: _twoPacks().loader(), preferredId: 'thabo');
        await a.initialize();
        expect(a.characterName, 'Thabo');
        a.dispose();
        final b = SpriteInterviewer(loader: _twoPacks().loader(), preferredId: 'gone');
        await b.initialize();
        expect(b.characterName, 'Amara');
        b.dispose();
        expect(b.isReady, isFalse);
      });
    });

    testWidgets('renders every state with the test pack and disposes cleanly', (tester) async {
      var t = 0.0;
      final r = SpriteInterviewer(loader: placeholderBundle().loader(), allowPlaceholders: true, clock: () => t);
      final c = InterviewerController(renderer: r, name: 'Lizzy', seed: 42);
      final ok = await tester.runAsync(() => c.initialize());
      expect(ok, isTrue);
      expect(c.name, 'Placeholder', reason: 'name comes from the pack');

      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 270, height: 338, child: AnimatedInterviewerView(controller: c)),
      ));
      Future<void> run(double secs) async {
        for (var i = 0; i < (secs * 30).round(); i++) {
          t += 1 / 30;
          await tester.pump(const Duration(milliseconds: 33));
        }
      }

      await run(0.5);
      c.onSpeechEvent(const SpeechStarted(1, 'Welcome. Tell me about yourself.', SpeechSource.cloudAudio,
          duration: Duration(seconds: 2)));
      expect(c.state.value, InterviewerState.speaking);
      await run(1.0);
      expect(c.pose.mouth.open, greaterThan(0), reason: 'visemes drive the mouth');
      c.onSpeechEvent(const SpeechEnded(1));
      c.setCandidateTurn(true);
      expect(c.state.value, InterviewerState.listening);
      await run(1.0);
      c.setCandidateTurn(false);
      expect(c.state.value, InterviewerState.thinking);
      await run(0.5);
      c.beginGoodbye();
      await run(1.0);
      expect(c.failure.value, isNull, reason: 'no paint errors');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      c.dispose();
      expect(r.isReady, isFalse, reason: 'images released');
    });
  });

  group('Renderer fallback', () {
    testWidgets('first failure falls through to the next renderer', (tester) async {
      final broken = _Broken();
      final failed = <String>[];
      final r = FallbackInterviewerRenderer([() => broken, () => _Ok()], onFallback: (k, _) => failed.add(k));
      await tester.runAsync(() => r.initialize());
      expect(r.kind, 'ok');
      expect(r.characterName, 'Okay');
      expect(broken.disposed, 1, reason: 'failed renderer is disposed');
      expect(failed, ['broken']);
      r.dispose();
    });

    testWidgets('all fail -> throws, controller reports failure (voice-only)', (tester) async {
      final r = FallbackInterviewerRenderer([() => _Broken(), () => _Broken()]);
      final c = InterviewerController(renderer: r, name: 'Lizzy');
      final ok = await tester.runAsync(() => c.initialize());
      expect(ok, isFalse);
      expect(c.failure.value?.reason, 'init');
      c.dispose();
    });

    testWidgets('sprite flag with a broken pack falls back to vector Lizzy', (tester) async {
      final b = _twoPacks()..files.remove('assets/interviewers/amara/head.png');
      final fallbacks = <String>[];
      final c = InterviewerFactory.create(
        flags: _flags('sprite'),
        interviewStyle: 'friendly',
        seed: 1,
        characters: InterviewerCharacters(loader: b.loader(), flags: _flags('sprite')),
        onFallback: (k, _) => fallbacks.add(k),
      );
      final ok = await tester.runAsync(() => c.initialize());
      expect(ok, isTrue);
      expect(c.renderer.characterId, 'lizzy');
      expect(c.name, 'Lizzy');
      expect(fallbacks, ['sprite']);
      c.dispose();
    });

    testWidgets('sprite flag uses the saved character', (tester) async {
      SharedPreferences.setMockInitialValues({InterviewerCharacters.prefKey: 'thabo'});
      final b = _twoPacks();
      final c = InterviewerFactory.create(
        flags: _flags('sprite'),
        interviewStyle: 'neutral',
        characters: InterviewerCharacters(loader: b.loader(), flags: _flags('sprite')),
      );
      await tester.runAsync(() => c.initialize());
      expect(c.renderer.kind, 'sprite');
      expect(c.name, 'Thabo');
      c.dispose();
    });

    testWidgets('choosing built-in Lizzy under the sprite flag uses vector, no fallback', (tester) async {
      SharedPreferences.setMockInitialValues({InterviewerCharacters.prefKey: 'lizzy'});
      final fallbacks = <String>[];
      final c = InterviewerFactory.create(
        flags: _flags('sprite'),
        interviewStyle: 'friendly',
        characters: InterviewerCharacters(loader: _twoPacks().loader(), flags: _flags('sprite')),
        onFallback: (k, _) => fallbacks.add(k),
      );
      await tester.runAsync(() => c.initialize());
      expect(c.renderer.kind, 'vector');
      expect(fallbacks, isEmpty);
      c.dispose();
    });

    test('vector flag (default) never touches packs', () {
      final c = InterviewerFactory.create(flags: _flags('vector'), interviewStyle: 'friendly');
      expect(c.renderer.kind, 'vector');
      c.dispose();
    });
  });

  group('Character choice', () {
    testWidgets('only the built-in interviewer under the vector flag: no picker', (tester) async {
      final chars = InterviewerCharacters(loader: _twoPacks().loader(), flags: _flags('vector'));
      await tester.runAsync(() async {
        expect((await chars.available()).map((o) => o.id), ['lizzy']);
        expect(await chars.hasChoice(), isFalse);
      });
    });

    testWidgets('placeholder packs are never offered', (tester) async {
      final chars = InterviewerCharacters(loader: placeholderBundle().loader(), flags: _flags('sprite'));
      await tester.runAsync(() async => expect(await chars.hasChoice(), isFalse));
    });

    testWidgets('picker lists characters and saves the choice', (tester) async {
      final chars = InterviewerCharacters(loader: _twoPacks().loader(), flags: _flags('sprite'));
      final picked = <String>[];
      await tester.pumpWidget(MaterialApp(home: CharacterPickerScreen(characters: chars, onSelected: picked.add)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.text('Lizzy'), findsOneWidget);
      expect(find.text('Amara'), findsOneWidget);
      expect(find.text('Thabo'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('Interviewer Lizzy, selected')),
          matchesSemantics(label: 'Interviewer Lizzy, selected', isButton: true, hasSelectedState: true, isSelected: true, hasTapAction: true));

      await tester.tap(find.text('Thabo'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(picked, ['thabo']);
      expect(await tester.runAsync(chars.selectedId), 'thabo');
      expect(find.text('Thabo will interview you next time.'), findsOneWidget);
      // Tap targets are at least 48dp tall.
      expect(tester.getSize(find.ancestor(of: find.text('Amara'), matching: find.byType(InkWell))).height,
          greaterThanOrEqualTo(48));
    });
  });
}
