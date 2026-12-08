import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/sprite/character_manifest.dart';
import 'package:interviewai/interviewer/viseme.dart';

import 'sprite_test_support.dart';

Map<String, Object?> _valid() =>
    jsonDecode(File('$fixtureRoot${placeholderPath}character.json').readAsStringSync()) as Map<String, Object?>;

Map<String, Object?> _deepCopy(Map<String, Object?> m) => jsonDecode(jsonEncode(m)) as Map<String, Object?>;

void main() {
  group('CharacterManifest.parse', () {
    test('the placeholder pack manifest is valid', () {
      final r = CharacterManifest.parse(_valid());
      expect(r.errors, isEmpty);
      final m = r.manifest!;
      expect(m.id, 'placeholder_kit');
      expect(m.placeholder, isTrue);
      expect(m.canvas.width, 270);
      expect(m.visemes.length, 12);
      expect(m.blinkFrames.length, 2);
      expect(m.loops.keys, containsAll(['idle', 'listening']));
      expect(m.smile, isNotNull);
      expect(m.nod, isNotNull);
      // PNG and the non-default canvas are allowed but flagged.
      expect(r.warnings.any((w) => w.contains('WebP')), isTrue);
      expect(r.warnings.any((w) => w.contains('1080x1350')), isTrue);
    });

    test('documented example in docs/interviewer-character-pack.md is valid', () {
      final doc = File('docs/interviewer-character-pack.md').readAsStringSync()
          .replaceAll('\r\n', '\n'); // same on Windows checkouts
      final match = RegExp(r'```json\n([\s\S]*?)\n```').firstMatch(doc);
      expect(match, isNotNull, reason: 'the doc must contain a ```json example');
      final r = CharacterManifest.parse(jsonDecode(match!.group(1)!));
      expect(r.errors, isEmpty);
      expect(r.warnings, isEmpty, reason: 'the example is a release-quality manifest');
      expect(r.manifest!.canvas.width, 1080);
      expect(r.manifest!.canvas.height, 1350);
    });

    test('non-object JSON is rejected', () {
      expect(CharacterManifest.parse('hello').isValid, isFalse);
      expect(CharacterManifest.parse(null).isValid, isFalse);
      expect(CharacterManifest.parse([1, 2]).isValid, isFalse);
    });

    final cases = <String, void Function(Map<String, Object?>)>{
      'wrong schema version': (m) => m['schemaVersion'] = 2,
      'missing id': (m) => m.remove('id'),
      'bad id characters': (m) => m['id'] = 'Bad Id!',
      'name too long': (m) => m['name'] = 'A' * 30,
      'missing canvas': (m) => m.remove('canvas'),
      'canvas too big': (m) => (m['canvas'] as Map)['width'] = 5000,
      'canvas not a number': (m) => (m['canvas'] as Map)['height'] = 'tall',
      'missing license': (m) => m.remove('license'),
      'unlicensed art type': (m) => (m['license'] as Map)['type'] = 'found-online',
      'missing body layer': (m) => (m['layers'] as Map).remove('body'),
      'missing head layer': (m) => (m['layers'] as Map).remove('head'),
      'jpeg image': (m) => (m['layers'] as Map)['body'] = 'body.jpg',
      'path escaping the pack': (m) => (m['layers'] as Map)['head'] = '../secret.png',
      'absolute path': (m) => (m['layers'] as Map)['head'] = '/etc/head.png',
      'missing viseme': (m) => ((m['mouth'] as Map)['visemes'] as Map).remove('TH'),
      'mouth anchor outside canvas': (m) => (m['mouth'] as Map)['anchor'] = [9999, 10],
      'mouth size zero': (m) => (m['mouth'] as Map)['size'] = [0, 10],
      'missing head pivot': (m) => (m['anchors'] as Map).remove('headPivot'),
      'no blink frames': (m) => (m['eyes'] as Map)['blink'] = <String>[],
      'loop fps too high': (m) => ((m['loops'] as Map)['idle'] as Map)['fps'] = 120,
      'loop without frames': (m) => ((m['loops'] as Map)['idle'] as Map)['frames'] = <String>[],
      'motion negative': (m) => m['motion'] = {'yawPx': -5},
      'placeholder not a bool': (m) => m['placeholder'] = 'yes',
    };
    for (final c in cases.entries) {
      test('rejects: ${c.key}', () {
        final m = _deepCopy(_valid());
        c.value(m);
        final r = CharacterManifest.parse(m);
        expect(r.isValid, isFalse);
        expect(r.errors, isNotEmpty);
      });
    }

    test('reports every problem at once, never throws', () {
      final r = CharacterManifest.parse({'schemaVersion': 1, 'layers': 7, 'mouth': {'visemes': {}}});
      expect(r.isValid, isFalse);
      expect(r.errors.length, greaterThan(10));
      expect(r.errors.where((e) => e.contains('mouth.visemes.')).length, 12);
    });

    test('unknown viseme and loop names are warnings, not errors', () {
      final m = _deepCopy(_valid());
      ((m['mouth'] as Map)['visemes'] as Map)['XX'] = 'mouth_rest.png';
      (m['loops'] as Map)['dance'] = {'fps': 2, 'frames': ['idle_0.png']};
      final r = CharacterManifest.parse(m);
      expect(r.isValid, isTrue);
      expect(r.warnings.any((w) => w.contains('XX')), isTrue);
      expect(r.warnings.any((w) => w.contains('dance')), isTrue);
    });

    test('allImages lists each image once', () {
      final m = CharacterManifest.parse(_valid()).manifest!;
      expect(m.allImages.length, 24); // bg, body, head, 12 mouths, 3 eyes, 2 overlays, 4 loop frames
      for (final v in Viseme.values) {
        expect(m.allImages, contains(m.visemes[v]));
      }
    });
  });
}
