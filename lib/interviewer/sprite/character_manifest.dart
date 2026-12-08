import 'dart:ui' show Offset, Size;

import '../viseme.dart';

/// A rectangle-sized image placed at an anchor in the character canvas.
class SpriteSlot {
  const SpriteSlot({required this.anchor, required this.size});

  /// Centre of the image, in canvas pixels.
  final Offset anchor;

  /// Width and height every image in this slot must have, in pixels.
  final Size size;
}

/// A looping frame sequence (idle or listening body, goodbye wave).
class SpriteLoop {
  const SpriteLoop({required this.frames, required this.fps});
  final List<String> frames;
  final double fps;
}

/// Optional overlay faded in by a pose value (smile, nod).
class SpriteOverlay {
  const SpriteOverlay({required this.image, required this.slot, this.followsHead = true});
  final String image;
  final SpriteSlot slot;
  final bool followsHead;
}

/// How far the head layer moves for the pose's head angles.
class SpriteMotion {
  const SpriteMotion({
    this.yawPx = 16,
    this.pitchPx = 14,
    this.rollScale = 1,
    this.breathPx = 4,
    this.gazePx = 8,
  });
  /// Head shift in canvas pixels at 0.1 rad of yaw / pitch (a typical
  /// glance or nod).
  final double yawPx;
  final double pitchPx;
  final double rollScale;
  final double breathPx;
  final double gazePx;
}

/// Licensing declared by the pack. Only original or commercially licensed
/// art may ship (see docs/interviewer-character-pack.md).
class SpriteLicense {
  const SpriteLicense({required this.type, required this.holder, this.notes = ''});
  final String type; // 'original' | 'commercial'
  final String holder;
  final String notes;
}

/// A validated `character.json` (schema version 1).
///
/// All paths are relative to the pack folder. Only [CharacterManifest.parse]
/// creates instances, so a manifest that exists is structurally valid; the
/// images themselves are checked by the loader.
class CharacterManifest {
  CharacterManifest._({
    required this.id,
    required this.name,
    required this.version,
    required this.placeholder,
    required this.canvas,
    required this.license,
    required this.background,
    required this.body,
    required this.head,
    required this.hairFront,
    required this.headPivot,
    required this.mouth,
    required this.visemes,
    required this.eyes,
    required this.eyesOpen,
    required this.blinkFrames,
    required this.smile,
    required this.nod,
    required this.loops,
    required this.motion,
  });

  static const int schemaVersion = 1;

  /// Hard limits (documented in docs/interviewer-character-pack.md).
  static const int maxCanvasSide = 2048;
  static const int maxPackBytes = 4 * 1024 * 1024;
  static const int maxLoopFrames = 48;
  static const Set<String> allowedExtensions = {'webp', 'png'};
  static const Set<String> allowedLicenses = {'original', 'commercial'};
  static const Set<String> loopNames = {'idle', 'listening', 'goodbye'};

  final String id;
  final String name;
  final String version;

  /// Placeholder art for testing the engine; never offered in release
  /// builds.
  final bool placeholder;
  final Size canvas;
  final SpriteLicense license;

  // Full-canvas layers (each must be exactly [canvas] in size).
  final String? background;
  final String body;
  final String head;
  final String? hairFront;

  /// Point the head rotates about (base of the neck), canvas pixels.
  final Offset headPivot;

  final SpriteSlot mouth;
  final Map<Viseme, String> visemes; // all 12
  final SpriteSlot eyes;
  final String eyesOpen;
  final List<String> blinkFrames; // half-closed .. closed
  final SpriteOverlay? smile;
  final SpriteOverlay? nod;
  final Map<String, SpriteLoop> loops;
  final SpriteMotion motion;

  /// Every image path the pack uses, each once.
  Set<String> get allImages => {
        if (background != null) background!,
        body,
        head,
        if (hairFront != null) hairFront!,
        ...visemes.values,
        eyesOpen,
        ...blinkFrames,
        if (smile != null) smile!.image,
        if (nod != null) nod!.image,
        for (final l in loops.values) ...l.frames,
      };

  /// Validates [json]. Never throws: returns errors instead.
  static ManifestResult parse(Object? json) {
    final errors = <String>[];
    final warnings = <String>[];
    if (json is! Map) {
      return ManifestResult._(null, const ['character.json must be a JSON object'], const []);
    }
    final j = json.cast<Object?, Object?>();

    String? str(Map m, String key, String where, {bool required = true}) {
      final v = m[key];
      if (v == null) {
        if (required) errors.add('$where.$key is required');
        return null;
      }
      if (v is! String || v.trim().isEmpty) {
        errors.add('$where.$key must be a non-empty string');
        return null;
      }
      return v.trim();
    }

    Map? obj(Map m, String key, String where, {bool required = true}) {
      final v = m[key];
      if (v == null) {
        if (required) errors.add('$where.$key is required');
        return null;
      }
      if (v is! Map) {
        errors.add('$where.$key must be an object');
        return null;
      }
      return v;
    }

    double? number(Object? v, String where, {double min = -1e9, double max = 1e9}) {
      if (v is! num || !v.isFinite) {
        errors.add('$where must be a number');
        return null;
      }
      if (v < min || v > max) {
        errors.add('$where must be between $min and $max');
        return null;
      }
      return v.toDouble();
    }

    List<double>? pair(Object? v, String where, {double min = -1e9, double max = 1e9}) {
      if (v is! List || v.length != 2) {
        errors.add('$where must be [x, y]');
        return null;
      }
      final a = number(v[0], '$where[0]', min: min, max: max);
      final b = number(v[1], '$where[1]', min: min, max: max);
      return a == null || b == null ? null : [a, b];
    }

    String? image(Object? v, String where) {
      if (v is! String || v.trim().isEmpty) {
        errors.add('$where must be an image path');
        return null;
      }
      final p = v.trim();
      if (p.startsWith('/') || p.contains('..') || p.contains('\\')) {
        errors.add('$where must be a relative path inside the pack ("$p")');
        return null;
      }
      final ext = p.contains('.') ? p.split('.').last.toLowerCase() : '';
      if (!allowedExtensions.contains(ext)) {
        errors.add('$where must be .webp or .png ("$p")');
        return null;
      }
      if (ext == 'png') warnings.add('$where is PNG; use WebP for release packs');
      return p;
    }

    String? requiredImage(Map m, String key, String where) {
      if (m[key] == null) {
        errors.add('$where.$key is required');
        return null;
      }
      return image(m[key], '$where.$key');
    }

    final schema = j['schemaVersion'];
    if (schema != schemaVersion) {
      errors.add('schemaVersion must be $schemaVersion (got ${schema ?? 'nothing'})');
    }

    final id = str(j, 'id', 'character');
    if (id != null && !RegExp(r'^[a-z0-9_]{2,40}$').hasMatch(id)) {
      errors.add('character.id must be 2-40 lowercase letters, digits or _');
    }
    final name = str(j, 'name', 'character');
    if (name != null && name.length > 24) errors.add('character.name must be at most 24 characters');
    final version = str(j, 'version', 'character') ?? '';
    final placeholderRaw = j['placeholder'];
    if (placeholderRaw != null && placeholderRaw is! bool) errors.add('character.placeholder must be true or false');
    final placeholder = placeholderRaw == true;

    // Canvas.
    Size? canvas;
    final c = obj(j, 'canvas', 'character');
    if (c != null) {
      final w = number(c['width'], 'canvas.width', min: 64, max: maxCanvasSide.toDouble());
      final h = number(c['height'], 'canvas.height', min: 64, max: maxCanvasSide.toDouble());
      if (w != null && h != null) {
        if (w != w.roundToDouble() || h != h.roundToDouble()) errors.add('canvas size must be whole pixels');
        canvas = Size(w, h);
        if (w != 1080 || h != 1350) warnings.add('canvas is ${w.toInt()}x${h.toInt()}; 1080x1350 is recommended');
      }
    }

    bool inCanvas(List<double>? p) => p == null || canvas == null || (p[0] >= 0 && p[1] >= 0 && p[0] <= canvas.width && p[1] <= canvas.height);

    // License.
    SpriteLicense? license;
    final l = obj(j, 'license', 'character');
    if (l != null) {
      final type = str(l, 'type', 'license');
      if (type != null && !allowedLicenses.contains(type)) {
        errors.add('license.type must be "original" or "commercial"');
      }
      final holder = str(l, 'holder', 'license');
      final notes = l['notes'] is String ? l['notes'] as String : '';
      if (type != null && holder != null) license = SpriteLicense(type: type, holder: holder, notes: notes);
    }

    // Layers.
    String? background, body, head, hairFront;
    final layers = obj(j, 'layers', 'character');
    if (layers != null) {
      if (layers['background'] != null) background = image(layers['background'], 'layers.background');
      body = requiredImage(layers, 'body', 'layers');
      head = requiredImage(layers, 'head', 'layers');
      if (layers['hairFront'] != null) hairFront = image(layers['hairFront'], 'layers.hairFront');
    }

    // Anchors.
    Offset? headPivot;
    final anchors = obj(j, 'anchors', 'character');
    if (anchors != null) {
      final p = pair(anchors['headPivot'], 'anchors.headPivot');
      if (!inCanvas(p)) errors.add('anchors.headPivot is outside the canvas');
      if (p != null) headPivot = Offset(p[0], p[1]);
    }

    SpriteSlot? slot(Map m, String where) {
      final a = pair(m['anchor'], '$where.anchor');
      final s = pair(m['size'], '$where.size', min: 1, max: maxCanvasSide.toDouble());
      if (!inCanvas(a)) errors.add('$where.anchor is outside the canvas');
      if (a == null || s == null) return null;
      return SpriteSlot(anchor: Offset(a[0], a[1]), size: Size(s[0], s[1]));
    }

    // Mouth: all 12 visemes are required.
    SpriteSlot? mouth;
    final visemes = <Viseme, String>{};
    final m = obj(j, 'mouth', 'character');
    if (m != null) {
      mouth = slot(m, 'mouth');
      final v = obj(m, 'visemes', 'mouth');
      if (v != null) {
        for (final vis in Viseme.values) {
          if (v[vis.key] == null) {
            errors.add('mouth.visemes.${vis.key} is required');
          } else {
            final p = image(v[vis.key], 'mouth.visemes.${vis.key}');
            if (p != null) visemes[vis] = p;
          }
        }
        for (final k in v.keys) {
          if (Viseme.fromKey('$k') == null) warnings.add('mouth.visemes.$k is not a known viseme and is ignored');
        }
      }
    }

    // Eyes.
    SpriteSlot? eyes;
    String? eyesOpen;
    final blink = <String>[];
    final e = obj(j, 'eyes', 'character');
    if (e != null) {
      eyes = slot(e, 'eyes');
      eyesOpen = requiredImage(e, 'open', 'eyes');
      final b = e['blink'];
      if (b is! List || b.isEmpty || b.length > 4) {
        errors.add('eyes.blink must list 1-4 frames (half-closed to closed)');
      } else {
        for (var i = 0; i < b.length; i++) {
          final p = image(b[i], 'eyes.blink[$i]');
          if (p != null) blink.add(p);
        }
      }
    }

    // Overlays.
    SpriteOverlay? overlay(String key) {
      final o = (j['overlays'] is Map) ? (j['overlays'] as Map)[key] : null;
      if (o == null) return null;
      if (o is! Map) {
        errors.add('overlays.$key must be an object');
        return null;
      }
      final img = image(o['image'], 'overlays.$key.image');
      final s = slot(o, 'overlays.$key');
      if (img == null || s == null) return null;
      return SpriteOverlay(image: img, slot: s, followsHead: o['followsHead'] != false);
    }

    if (j['overlays'] != null && j['overlays'] is! Map) errors.add('overlays must be an object');
    final smile = overlay('smile');
    final nod = overlay('nod');

    // Loops.
    final loops = <String, SpriteLoop>{};
    final lp = j['loops'];
    if (lp != null) {
      if (lp is! Map) {
        errors.add('loops must be an object');
      } else {
        for (final entry in lp.entries) {
          final key = '${entry.key}';
          if (!loopNames.contains(key)) {
            warnings.add('loops.$key is not used (idle, listening, goodbye)');
            continue;
          }
          final v = entry.value;
          if (v is! Map) {
            errors.add('loops.$key must be an object');
            continue;
          }
          final fps = number(v['fps'], 'loops.$key.fps', min: 1, max: 30);
          final f = v['frames'];
          if (f is! List || f.isEmpty || f.length > maxLoopFrames) {
            errors.add('loops.$key.frames must list 1-$maxLoopFrames images');
            continue;
          }
          final frames = <String>[];
          for (var i = 0; i < f.length; i++) {
            final p = image(f[i], 'loops.$key.frames[$i]');
            if (p != null) frames.add(p);
          }
          if (fps != null && frames.length == f.length) loops[key] = SpriteLoop(frames: frames, fps: fps);
        }
      }
    }

    // Motion (optional; defaults are tuned for 1080x1350).
    var motion = const SpriteMotion();
    final mo = j['motion'];
    if (mo != null) {
      if (mo is! Map) {
        errors.add('motion must be an object');
      } else {
        double val(String k, double d, double max) =>
            mo[k] == null ? d : (number(mo[k], 'motion.$k', min: 0, max: max) ?? d);
        motion = SpriteMotion(
          yawPx: val('yawPx', 16, 80),
          pitchPx: val('pitchPx', 14, 80),
          rollScale: val('rollScale', 1, 2),
          breathPx: val('breathPx', 4, 30),
          gazePx: val('gazePx', 8, 40),
        );
      }
    }

    if (errors.isNotEmpty) return ManifestResult._(null, errors, warnings);
    return ManifestResult._(
      CharacterManifest._(
        id: id!,
        name: name!,
        version: version,
        placeholder: placeholder,
        canvas: canvas!,
        license: license!,
        background: background,
        body: body!,
        head: head!,
        hairFront: hairFront,
        headPivot: headPivot!,
        mouth: mouth!,
        visemes: visemes,
        eyes: eyes!,
        eyesOpen: eyesOpen!,
        blinkFrames: blink,
        smile: smile,
        nod: nod,
        loops: loops,
        motion: motion,
      ),
      const [],
      warnings,
    );
  }
}

/// Outcome of [CharacterManifest.parse].
class ManifestResult {
  ManifestResult._(this.manifest, this.errors, this.warnings);
  final CharacterManifest? manifest;
  final List<String> errors;
  final List<String> warnings;
  bool get isValid => manifest != null;
}
