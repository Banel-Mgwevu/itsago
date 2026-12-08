import 'dart:ui' show Color;

/// Hairstyles the vector renderer can draw.
enum VectorHairStyle { coils, bun }

/// A vector interviewer described entirely by data: palette, hairstyle and
/// a few proportions. The renderer has no character-specific code, so new
/// vector characters need only a new [VectorCharacter] (or a manifest with
/// a "vector" section, see docs/interviewer-character-pack.md).
class VectorCharacter {
  const VectorCharacter({
    required this.id,
    required this.name,
    this.version = '1.0.0',
    required this.skin,
    required this.skinShadow,
    required this.skinHighlight,
    required this.blush,
    required this.lip,
    required this.lipDark,
    required this.hair,
    required this.hairHighlight,
    required this.brow,
    required this.iris,
    required this.blazer,
    required this.blazerShadow,
    required this.blouse,
    required this.accent,
    required this.wall,
    required this.wallShade,
    this.hairStyle = VectorHairStyle.coils,
    this.faceWidth = 1.0,
    this.hoopEarrings = true,
  });

  final String id;
  final String name;
  final String version;

  final Color skin, skinShadow, skinHighlight, blush;
  final Color lip, lipDark;
  final Color hair, hairHighlight, brow, iris;
  final Color blazer, blazerShadow, blouse, accent;
  final Color wall, wallShade;
  final VectorHairStyle hairStyle;

  /// 0.9..1.1 face width multiplier.
  final double faceWidth;
  final bool hoopEarrings;

  /// The built-in interviewer: Lizzy (matches the existing voice, a warm
  /// female Chirp 3 HD voice, and the name the voice interviewer uses).
  static const VectorCharacter lizzy = VectorCharacter(
    id: 'lizzy',
    name: 'Lizzy',
    skin: Color(0xFF8E5B3C),
    skinShadow: Color(0xFF66402A),
    skinHighlight: Color(0xFFB57D57),
    blush: Color(0xFFA2503E),
    lip: Color(0xFF85453A),
    lipDark: Color(0xFF5E2D27),
    hair: Color(0xFF1C1411),
    hairHighlight: Color(0xFF3A2A22),
    brow: Color(0xFF231712),
    iris: Color(0xFF3A2416),
    blazer: Color(0xFF22404F),
    blazerShadow: Color(0xFF162B36),
    blouse: Color(0xFFF1E6D8),
    accent: Color(0xFFD3A64F),
    wall: Color(0xFFE8DFD3),
    wallShade: Color(0xFFD3C7B8),
  );

  /// Parses the "vector" section of a character manifest. Unknown or
  /// malformed colours fall back to [lizzy]'s, so bad data can't crash.
  factory VectorCharacter.fromJson(String id, String name, String version, Map<String, dynamic> j) {
    const d = lizzy;
    Color c(String key, Color fallback) => parseColor(j[key]) ?? fallback;
    return VectorCharacter(
      id: id,
      name: name,
      version: version,
      skin: c('skin', d.skin),
      skinShadow: c('skinShadow', d.skinShadow),
      skinHighlight: c('skinHighlight', d.skinHighlight),
      blush: c('blush', d.blush),
      lip: c('lip', d.lip),
      lipDark: c('lipDark', d.lipDark),
      hair: c('hair', d.hair),
      hairHighlight: c('hairHighlight', d.hairHighlight),
      brow: c('brow', d.brow),
      iris: c('iris', d.iris),
      blazer: c('blazer', d.blazer),
      blazerShadow: c('blazerShadow', d.blazerShadow),
      blouse: c('blouse', d.blouse),
      accent: c('accent', d.accent),
      wall: c('wall', d.wall),
      wallShade: c('wallShade', d.wallShade),
      hairStyle: switch (j['hairStyle']) {
        'bun' => VectorHairStyle.bun,
        _ => VectorHairStyle.coils,
      },
      faceWidth: ((j['faceWidth'] as num?)?.toDouble() ?? 1.0).clamp(0.9, 1.1),
      hoopEarrings: j['hoopEarrings'] is bool ? j['hoopEarrings'] as bool : true,
    );
  }

  /// "#RRGGBB" or "#AARRGGBB" -> Color, else null.
  static Color? parseColor(Object? raw) {
    if (raw is! String) return null;
    var s = raw.trim();
    if (s.startsWith('#')) s = s.substring(1);
    if (s.length == 6) s = 'FF$s';
    if (s.length != 8) return null;
    final v = int.tryParse(s, radix: 16);
    return v == null ? null : Color(v);
  }
}
