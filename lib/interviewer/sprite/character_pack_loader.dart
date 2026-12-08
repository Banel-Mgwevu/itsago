import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../../app_log.dart';
import 'character_manifest.dart';

/// A character pack failed to load. The interview carries on with the
/// vector interviewer (or voice-only).
class CharacterPackException implements Exception {
  CharacterPackException(this.packId, this.message, {this.details = const []});
  final String packId;
  final String message;
  final List<String> details;
  @override
  String toString() =>
      'CharacterPackException($packId): $message${details.isEmpty ? '' : ' - ${details.take(5).join('; ')}'}';
}

/// A pack whose manifest is valid (images not yet checked).
class CharacterPackInfo {
  const CharacterPackInfo({required this.path, required this.manifest, this.warnings = const []});

  /// Folder of the pack inside the bundle, with a trailing slash.
  final String path;
  final CharacterManifest manifest;
  final List<String> warnings;
  String get id => manifest.id;
}

/// A fully loaded pack: manifest plus decoded images. Owns the images:
/// call [dispose] when done.
class LoadedCharacterPack {
  LoadedCharacterPack._(this.manifest, this._images, this.totalBytes);
  final CharacterManifest manifest;
  final Map<String, ui.Image> _images;

  /// Compressed size of all images in the pack.
  final int totalBytes;
  bool _disposed = false;

  ui.Image image(String path) {
    final i = _images[path];
    if (i == null || _disposed) throw StateError('image $path not loaded');
    return i;
  }

  ui.Image? maybe(String? path) => path == null || _disposed ? null : _images[path];
  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final i in _images.values) {
      i.dispose();
    }
    _images.clear();
  }
}

/// Finds and loads character packs: `assets/interviewers/<id>/character.json`
/// plus its images. Adding a character needs no Dart changes: drop the
/// folder in and list it under `flutter: assets:` in pubspec.yaml.
///
/// Never throws anything but [CharacterPackException] from [load]; bad
/// packs are skipped by [discover].
class CharacterPackLoader {
  CharacterPackLoader({AssetBundle? bundle, Future<List<String>> Function()? listAssets, this.root = defaultRoot})
      : _bundle = bundle ?? rootBundle,
        _listAssets = listAssets;

  static const String defaultRoot = 'assets/interviewers/';

  final AssetBundle _bundle;
  final Future<List<String>> Function()? _listAssets;
  final String root;

  Future<List<String>> _assetKeys() async {
    if (_listAssets != null) return _listAssets();
    final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
    return manifest.listAssets();
  }

  /// All packs with a valid manifest whose id matches its folder name.
  /// Placeholder packs are included only when [includePlaceholders] is set
  /// (tests and debug tooling; never offered to users).
  Future<List<CharacterPackInfo>> discover({bool includePlaceholders = false}) async {
    final List<String> keys;
    try {
      keys = await _assetKeys();
    } catch (e) {
      appLog('Interviewer packs: could not list assets - $e');
      return const [];
    }
    final pattern = RegExp('^${RegExp.escape(root)}([a-z0-9_]+)/character\\.json\$');
    final found = <CharacterPackInfo>[];
    for (final key in keys) {
      final m = pattern.firstMatch(key);
      if (m == null) continue;
      final folder = m.group(1)!;
      try {
        final info = await _readManifest('$root$folder/', folder);
        if (info.manifest.placeholder && !includePlaceholders) continue;
        found.add(info);
      } on CharacterPackException catch (e) {
        appLog('Interviewer packs: skipping $folder - $e');
      }
    }
    found.sort((a, b) => a.manifest.name.compareTo(b.manifest.name));
    return found;
  }

  Future<CharacterPackInfo> _readManifest(String path, String folder) async {
    final Object? json;
    try {
      json = jsonDecode(await _bundle.loadString('${path}character.json', cache: false));
    } catch (e) {
      throw CharacterPackException(folder, 'character.json is missing or not valid JSON', details: ['$e']);
    }
    final r = CharacterManifest.parse(json);
    if (!r.isValid) throw CharacterPackException(folder, 'invalid character.json', details: r.errors);
    if (r.manifest!.id != folder) {
      throw CharacterPackException(folder, 'id "${r.manifest!.id}" does not match its folder "$folder"');
    }
    return CharacterPackInfo(path: path, manifest: r.manifest!, warnings: r.warnings);
  }

  /// Loads and checks every image of [info]: exists, decodes, has the size
  /// the manifest promises, and the whole pack fits the size budget.
  Future<LoadedCharacterPack> load(CharacterPackInfo info) async {
    final m = info.manifest;
    final expected = <String, ui.Size>{
      if (m.background != null) m.background!: m.canvas,
      m.body: m.canvas,
      m.head: m.canvas,
      if (m.hairFront != null) m.hairFront!: m.canvas,
      for (final v in m.visemes.values) v: m.mouth.size,
      m.eyesOpen: m.eyes.size,
      for (final b in m.blinkFrames) b: m.eyes.size,
      if (m.smile != null) m.smile!.image: m.smile!.slot.size,
      if (m.nod != null) m.nod!.image: m.nod!.slot.size,
      for (final l in m.loops.values)
        for (final f in l.frames) f: m.canvas,
    };

    final images = <String, ui.Image>{};
    final problems = <String>[];
    var total = 0;
    try {
      for (final e in expected.entries) {
        final ByteData data;
        try {
          data = await _bundle.load('${info.path}${e.key}');
        } catch (_) {
          problems.add('missing image ${e.key}');
          continue;
        }
        total += data.lengthInBytes;
        if (total > CharacterManifest.maxPackBytes) {
          throw CharacterPackException(m.id, 'pack is larger than 4 MB');
        }
        final ui.Image img;
        try {
          img = await _decode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
        } catch (err) {
          problems.add('${e.key} could not be decoded');
          continue;
        }
        images[e.key] = img;
        if (img.width != e.value.width.round() || img.height != e.value.height.round()) {
          problems.add('${e.key} is ${img.width}x${img.height}, expected '
              '${e.value.width.round()}x${e.value.height.round()}');
        }
      }
      if (problems.isNotEmpty) throw CharacterPackException(m.id, 'pack images are invalid', details: problems);
      return LoadedCharacterPack._(m, images, total);
    } catch (e) {
      // Never leave decoded images behind on failure.
      for (final i in images.values) {
        i.dispose();
      }
      if (e is CharacterPackException) rethrow;
      throw CharacterPackException(m.id, 'unexpected error', details: ['$e']);
    }
  }

  static Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }
}
