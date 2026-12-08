import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:interviewai/interviewer/sprite/character_pack_loader.dart';

const fixtureRoot = 'test/fixtures/';
const placeholderPath = 'assets/interviewers/placeholder_kit/';

/// An asset bundle backed by an in-memory map, so tests can break packs on
/// purpose (missing files, bad JSON, wrong sizes).
class MemoryBundle extends CachingAssetBundle {
  MemoryBundle(this.files);
  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async {
    final b = files[key];
    if (b == null) throw StateError('Unable to load asset: $key');
    return ByteData.sublistView(b);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final b = files[key];
    if (b == null) throw StateError('Unable to load asset: $key');
    return utf8.decode(b);
  }

  CharacterPackLoader loader() => CharacterPackLoader(bundle: this, listAssets: () async => files.keys.toList());

  Map<String, Object?> manifestOf(String packPath) =>
      jsonDecode(utf8.decode(files['${packPath}character.json']!)) as Map<String, Object?>;

  void setManifest(String packPath, Map<String, Object?> json) =>
      files['${packPath}character.json'] = Uint8List.fromList(utf8.encode(jsonEncode(json)));

  /// Copies a pack under a new folder (and id).
  void clonePack(String from, String id) {
    final to = 'assets/interviewers/$id/';
    for (final k in files.keys.where((k) => k.startsWith(from)).toList()) {
      files[to + k.substring(from.length)] = files[k]!;
    }
    final m = manifestOf(to)..['id'] = id;
    setManifest(to, m);
  }
}

/// The committed placeholder pack, loaded from test/fixtures.
MemoryBundle placeholderBundle() {
  final files = <String, Uint8List>{};
  final dir = Directory('$fixtureRoot$placeholderPath');
  for (final f in dir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    files['$placeholderPath$name'] = f.readAsBytesSync();
  }
  return MemoryBundle(files);
}
