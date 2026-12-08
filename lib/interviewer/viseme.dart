import 'dart:math' as math;

/// The 12 mouth-shape categories every renderer supports.
enum Viseme {
  rest,
  ai, // A / I
  e,
  o,
  u,
  mbp, // M / B / P
  fv, // F / V
  l,
  th,
  sz, // S / Z
  chj, // CH / J (also SH)
  rw; // R / W

  /// Manifest key, e.g. "AI" or "MBP" (see docs/interviewer-character-pack.md).
  String get key => switch (this) {
        Viseme.rest => 'REST',
        Viseme.ai => 'AI',
        Viseme.e => 'E',
        Viseme.o => 'O',
        Viseme.u => 'U',
        Viseme.mbp => 'MBP',
        Viseme.fv => 'FV',
        Viseme.l => 'L',
        Viseme.th => 'TH',
        Viseme.sz => 'SZ',
        Viseme.chj => 'CHJ',
        Viseme.rw => 'RW',
      };

  static Viseme? fromKey(String key) {
    for (final v in Viseme.values) {
      if (v.key == key.toUpperCase()) return v;
    }
    return null;
  }
}

/// A renderer-independent mouth shape. All channels are 0..1 except
/// [width] (-1 = rounded/pursed, 0 = neutral, +1 = wide/spread).
class MouthPose {
  MouthPose({
    this.open = 0,
    this.width = 0,
    this.press = 0,
    this.teeth = 0,
    this.tongue = 0,
    this.tuck = 0,
  });

  double open; // jaw / lip opening
  double width; // spread vs rounded
  double press; // lips pressed together (M/B/P)
  double teeth; // upper teeth visible
  double tongue; // tongue visible (L / TH)
  double tuck; // lower lip tucked under upper teeth (F/V)

  static final Map<Viseme, MouthPose> targets = {
    Viseme.rest: MouthPose(open: 0.0, width: 0.0, press: 0.25),
    Viseme.ai: MouthPose(open: 0.78, width: 0.30, teeth: 0.55, tongue: 0.15),
    Viseme.e: MouthPose(open: 0.42, width: 0.72, teeth: 0.85),
    Viseme.o: MouthPose(open: 0.62, width: -0.65, teeth: 0.15),
    Viseme.u: MouthPose(open: 0.24, width: -0.95),
    Viseme.mbp: MouthPose(open: 0.0, width: 0.05, press: 1.0),
    Viseme.fv: MouthPose(open: 0.12, width: 0.25, teeth: 0.9, tuck: 1.0),
    Viseme.l: MouthPose(open: 0.40, width: 0.25, teeth: 0.6, tongue: 0.9),
    Viseme.th: MouthPose(open: 0.20, width: 0.30, teeth: 0.7, tongue: 1.0),
    Viseme.sz: MouthPose(open: 0.10, width: 0.62, teeth: 1.0),
    Viseme.chj: MouthPose(open: 0.26, width: -0.45, teeth: 0.8),
    Viseme.rw: MouthPose(open: 0.18, width: -0.80, teeth: 0.2),
  };

  void setFrom(MouthPose o) {
    open = o.open;
    width = o.width;
    press = o.press;
    teeth = o.teeth;
    tongue = o.tongue;
    tuck = o.tuck;
  }

  /// this = lerp(a, b, t) without allocating.
  void setLerp(MouthPose a, MouthPose b, double t) {
    open = a.open + (b.open - a.open) * t;
    width = a.width + (b.width - a.width) * t;
    press = a.press + (b.press - a.press) * t;
    teeth = a.teeth + (b.teeth - a.teeth) * t;
    tongue = a.tongue + (b.tongue - a.tongue) * t;
    tuck = a.tuck + (b.tuck - a.tuck) * t;
  }

  /// Moves every channel toward [target] by factor [k] (0..1).
  void approach(MouthPose target, double k) => setLerp(this, target, k);

  /// The viseme this pose most resembles (used by frame-based renderers).
  Viseme nearestViseme() {
    var best = Viseme.rest;
    var bestD = double.infinity;
    for (final entry in targets.entries) {
      final t = entry.value;
      final d = _sq(open - t.open) * 2.0 +
          _sq(width - t.width) +
          _sq(press - t.press) * 1.5 +
          _sq(teeth - t.teeth) * 0.5 +
          _sq(tongue - t.tongue) * 0.8 +
          _sq(tuck - t.tuck) * 1.2;
      if (d < bestD) {
        bestD = d;
        best = entry.key;
      }
    }
    return best;
  }

  static double _sq(double x) => x * x;

  @override
  String toString() => 'MouthPose(open ${open.toStringAsFixed(2)}, width ${width.toStringAsFixed(2)}, '
      'press ${press.toStringAsFixed(2)})';
}

/// One utterance turned into a timed viseme sequence.
///
/// Built from the text alone, so it is an approximation: real speech
/// timing comes from the audio clock (position/duration) or word-boundary
/// events, which re-anchor and rescale this timeline (see
/// [SpeechAnimationSynchronizer]).
class VisemeTimeline {
  VisemeTimeline._(this.visemes, this.starts, this.emphasis, this.wordStartSegment,
      this.wordCharStart, this.wordStartTime, this._estimatedDuration)
      : duration = _estimatedDuration;

  /// Average seconds per weight unit (one ordinary phoneme ~ 80 ms).
  static const double secondsPerUnit = 0.08;
  static const double commaPause = 0.22;
  static const double sentencePause = 0.40;
  static const double wordGap = 0.035;

  final List<Viseme> visemes;
  final List<double> starts; // seconds, same length as visemes
  final List<double> emphasis; // per segment openness multiplier
  final List<int> wordStartSegment; // segment index where each word starts
  final List<int> wordCharStart; // char offset of each word in the text
  final List<double> wordStartTime; // seconds (current scale)
  final double _estimatedDuration;

  /// Current total length in seconds (changes when [scaleTo] is called).
  double duration;
  double _scale = 1.0;

  bool get isEmpty => visemes.isEmpty;

  /// Stretches the timeline so it lasts [seconds] (e.g. the real audio
  /// length). Idempotent for the same value.
  void scaleTo(double seconds) {
    if (seconds <= 0 || _estimatedDuration <= 0) return;
    final newScale = seconds / _estimatedDuration;
    final ratio = newScale / _scale;
    if ((ratio - 1).abs() < 1e-6) return;
    for (var i = 0; i < starts.length; i++) {
      starts[i] *= ratio;
    }
    for (var i = 0; i < wordStartTime.length; i++) {
      wordStartTime[i] *= ratio;
    }
    _scale = newScale;
    duration = _estimatedDuration * newScale;
  }

  /// Index of the segment playing at time [t] (seconds), or -1 past the end.
  int segmentAt(double t) {
    if (visemes.isEmpty || t < 0 || t >= duration) return -1;
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  double segmentEnd(int i) => i + 1 < starts.length ? starts[i + 1] : duration;

  /// Word index whose text starts at or just before [charOffset].
  int wordIndexForChar(int charOffset) {
    var idx = -1;
    for (var i = 0; i < wordCharStart.length; i++) {
      if (wordCharStart[i] <= charOffset) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  /// Builds the timeline for [text]. [seed] varies per-word emphasis
  /// deterministically so repeated phrases don't look identical.
  factory VisemeTimeline.fromText(String text, {int seed = 0}) {
    final visemes = <Viseme>[];
    final weights = <double>[];
    final emphasis = <double>[];
    final wordStartSegment = <int>[];
    final wordCharStart = <int>[];
    final wordStartUnits = <double>[];

    var units = 0.0;
    final rnd = math.Random(seed ^ text.length);
    final lower = text.toLowerCase();

    void add(Viseme v, double w, double emph) {
      // Collapse identical neighbours into one longer segment.
      if (visemes.isNotEmpty && visemes.last == v) {
        weights[weights.length - 1] += w * 0.6;
        units += w * 0.6;
        return;
      }
      visemes.add(v);
      weights.add(w);
      emphasis.add(emph);
      units += w;
    }

    final wordRe = RegExp(r"[a-z0-9']+|[.,;:!?\-]");
    for (final m in wordRe.allMatches(lower)) {
      final token = m.group(0)!;
      if (token.length == 1 && '.,;:!?-'.contains(token)) {
        final pause = (token == ',' || token == ';' || token == ':' || token == '-')
            ? commaPause
            : sentencePause;
        add(Viseme.rest, pause / secondsPerUnit, 1.0);
        continue;
      }
      // Short gap between words: mouth relaxes, but not fully.
      if (wordStartSegment.isNotEmpty && visemes.isNotEmpty && visemes.last != Viseme.rest) {
        add(Viseme.rest, wordGap / secondsPerUnit, 1.0);
      }
      wordStartSegment.add(visemes.length);
      wordCharStart.add(m.start);
      wordStartUnits.add(units);
      final emph = 0.82 + rnd.nextDouble() * 0.30;
      for (final p in _wordToVisemes(token)) {
        add(p.$1, p.$2, emph);
      }
    }
    if (visemes.isNotEmpty && visemes.last != Viseme.rest) {
      add(Viseme.rest, 0.12 / secondsPerUnit, 1.0);
    }

    final starts = List<double>.filled(visemes.length, 0);
    var acc = 0.0;
    for (var i = 0; i < visemes.length; i++) {
      starts[i] = acc * secondsPerUnit;
      acc += weights[i];
    }
    final wordStartTime = [for (final u in wordStartUnits) u * secondsPerUnit];
    return VisemeTimeline._(visemes, starts, emphasis, wordStartSegment, wordCharStart,
        wordStartTime, acc * secondsPerUnit);
  }

  /// Grapheme-to-viseme rules for English. Returns (viseme, weight) pairs.
  static List<(Viseme, double)> _wordToVisemes(String w) {
    final out = <(Viseme, double)>[];
    final s = w.replaceAll("'", '');
    var i = 0;
    bool at(String sub) => s.startsWith(sub, i);
    final silentE = s.length > 2 && s.endsWith('e') && !s.endsWith('ee');
    while (i < s.length) {
      final c = s[i];
      // Skip doubled consonants ("ll", "ss").
      if (i > 0 && c == s[i - 1] && !'aeiou'.contains(c)) {
        i++;
        continue;
      }
      if (silentE && i == s.length - 1) break;
      if (at('th')) {
        out.add((Viseme.th, 0.9));
        i += 2;
      } else if (at('ch') || at('sh') || at('tch')) {
        out.add((Viseme.chj, 0.95));
        i += at('tch') ? 3 : 2;
      } else if (at('ph')) {
        out.add((Viseme.fv, 0.9));
        i += 2;
      } else if (at('wh')) {
        out.add((Viseme.rw, 0.8));
        i += 2;
      } else if (at('ng')) {
        out.add((Viseme.e, 0.55));
        i += 2;
      } else if (at('oo')) {
        out.add((Viseme.u, 1.15));
        i += 2;
      } else if (at('ee') || at('ea') || at('ie')) {
        out.add((Viseme.e, 1.05));
        i += 2;
      } else if (at('ou') || at('ow')) {
        out
          ..add((Viseme.o, 0.8))
          ..add((Viseme.u, 0.55));
        i += 2;
      } else if (at('oi') || at('oy')) {
        out
          ..add((Viseme.o, 0.75))
          ..add((Viseme.e, 0.5));
        i += 2;
      } else if (at('ai') || at('ay') || at('ei') || at('ey')) {
        out
          ..add((Viseme.ai, 0.75))
          ..add((Viseme.e, 0.45));
        i += 2;
      } else if (at('au') || at('aw')) {
        out.add((Viseme.o, 1.0));
        i += 2;
      } else {
        final r = _letter(c, i == s.length - 1);
        if (r != null) out.add(r);
        i++;
      }
    }
    if (out.isEmpty) out.add((Viseme.ai, 0.8)); // e.g. a bare number
    return out;
  }

  static (Viseme, double)? _letter(String c, bool last) => switch (c) {
        'a' => (Viseme.ai, 1.1),
        'e' => (Viseme.e, 0.9),
        'i' => (Viseme.ai, 0.9),
        'o' => (Viseme.o, 1.1),
        'u' => (Viseme.u, 0.95),
        'y' => last ? (Viseme.e, 0.9) : (Viseme.e, 0.5),
        'm' || 'b' || 'p' => (Viseme.mbp, 0.8),
        'f' || 'v' => (Viseme.fv, 0.85),
        'l' || 't' || 'd' || 'n' => (Viseme.l, 0.6),
        's' || 'z' || 'c' || 'x' => (Viseme.sz, 0.85),
        'j' => (Viseme.chj, 0.8),
        'g' => (Viseme.e, 0.55),
        'r' || 'w' || 'q' => (Viseme.rw, 0.75),
        'k' || 'h' => (Viseme.e, 0.5),
        _ when c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57 => (Viseme.ai, 1.4), // digits
        _ => null,
      };
}
