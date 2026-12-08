/// Pure scoring maths for one interview answer: fillers, tone, voice,
/// on-camera presence, and how they blend into the final score.
///
/// No UI, network or timers - the interview engine calls these, and unit
/// tests pin the numbers down so scoring can't drift by accident.
class AnswerScoring {
  AnswerScoring._();

  /// Single-word fillers, matched against each word in the answer.
  static const fillerWords = [
    'um', 'uh', 'like', 'so', 'actually', 'basically', 'well', 'okay', 'right',
  ];

  /// Multi-word fillers, counted as phrases.
  static const fillerPhrases = ['you know'];

  static const _positive = ['good', 'great', 'excellent', 'amazing', 'love', 'excited', 'passionate'];
  static const _negative = ['bad', 'terrible', 'hate', 'difficult', 'problem', 'issue', 'struggle'];

  static int wordCount(String text) =>
      text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;

  /// A transcript placeholder like "[NO RESPONSE - SILENT]", or under
  /// three words, counts as no real answer.
  static bool isNoResponse(String transcript) =>
      transcript.startsWith('[') || wordCount(transcript.trim()) < 3;

  /// Every filler used, in order (phrases included).
  static List<String> fillers(String text) {
    final lower = text.toLowerCase();
    final found = lower
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^\w]'), ''))
        .where(fillerWords.contains)
        .toList();
    final clean = lower.replaceAll(RegExp(r'[^\w\s]'), ' ');
    for (final p in fillerPhrases) {
      found.addAll(List.filled(RegExp('\\b$p\\b').allMatches(clean).length, p));
    }
    return found;
  }

  /// Positivity of the wording: label plus a score in roughly -1..1.
  static ({String label, double score}) sentiment(String text) {
    final ws = text.toLowerCase().split(' ');
    final p = ws.where((w) => _positive.any(w.contains)).length;
    final n = ws.where((w) => _negative.any(w.contains)).length;
    if (p > n) return (label: 'Positive', score: 0.3 + (p - n) * 0.1);
    if (n > p) return (label: 'Negative', score: -(0.3 + (n - p) * 0.1));
    return (label: 'Neutral', score: 0.0);
  }

  /// VOICE (0-100): amount said for the time available, speaking pace, and
  /// filler usage. Calibrated for answers of up to 2 minutes (a comfortable
  /// ~2-2.5 words/sec).
  static double voice({required int words, required int fillers, required int seconds}) {
    final double wordScore = words < 12 ? 20.0
        : words < 30 ? 55.0
        : words <= 320 ? 100.0
        : 85.0; // very long - slightly penalise rambling

    double paceScore = 65.0;
    if (seconds > 0 && words > 0) {
      final wps = words / seconds;
      if (wps >= 1.5 && wps <= 3.0) {
        paceScore = 95.0;
      } else if (wps >= 1.0 && wps <= 3.8) {
        paceScore = 78.0;
      } else if (wps < 0.5 || wps > 4.5) {
        paceScore = 40.0;
      }
    }

    final ratio = words > 0 ? fillers / words : 0.0;
    final double fillerScore = ratio <= 0.03 ? 100.0
        : ratio <= 0.08 ? 75.0
        : ratio <= 0.15 ? 45.0
        : 20.0;

    return (wordScore * 0.40) + (paceScore * 0.30) + (fillerScore * 0.30);
  }

  /// PRESENCE (0-100): staying framed and facing the camera. Uses face
  /// presence and how often the "face lost" warning fired.
  static double posture({required bool faceDetected, required int faceWarnings}) =>
      ((faceDetected ? 88.0 : 35.0) - faceWarnings * 10.0).clamp(0.0, 100.0);

  /// TONE (30-95): maps sentiment -1..1 so neutral answers sit at a fair
  /// baseline instead of being punished.
  static double tone(double sentimentScore) =>
      (62.0 + sentimentScore * 55.0).clamp(30.0, 95.0);

  /// The answer's final score. What they SAID (content) counts most;
  /// delivery and camera signals only nudge it - front-camera eye contact
  /// in particular is noisy. Weak content caps the score so good delivery
  /// can't rescue a non-answer.
  static double blend({
    required double content,
    required double voice,
    required double posture,
    required double eye,
    required double tone,
    required bool noResponse,
  }) {
    final blended = ((content * 0.75) +
            (voice * 0.10) +
            (posture * 0.05) +
            (eye * 0.05) +
            (tone * 0.05))
        .clamp(0.0, 100.0);
    if (noResponse) return blended.clamp(2.0, 8.0);
    if (content < 15) return blended.clamp(3.0, 15.0);
    if (content < 30) return blended.clamp(10.0, 32.0);
    return blended.clamp(20.0, 96.0);
  }

  /// Label shown for a score.
  static String emotionFor(double score) => score >= 83 ? 'Very Confident'
      : score >= 73 ? 'Confident'
      : score >= 63 ? 'Composed'
      : score >= 50 ? 'Neutral'
      : score >= 38 ? 'Nervous'
      : 'Very Nervous';
}
