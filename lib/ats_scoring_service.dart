import 'dart:convert';
import 'cloud_function_service.dart';

class ATSScoringService {

  static Future<ATSScore> score({
    required String cvText,
    required String jobDescription,
    required String jobTitle,
    required String company,
  }) async {
    final hasJD = jobDescription.trim().isNotEmpty;

    final prompt =
      'You are an expert ATS (Applicant Tracking System) analyst.\n\n'
      'Score this CV for the role of "$jobTitle" at "$company".\n'
      '${hasJD ? "Job Description:\n$jobDescription\n\n" : ""}'
      'CV Content:\n$cvText\n\n'
      'Evaluate and return ONLY valid JSON with no markdown:\n'
      '{\n'
      '  "score": <integer 0-100>,\n'
      '  "grade": "<EXCELLENT|STRONG|GOOD|FAIR|WEAK>",\n'
      '  "summary": "<2 sentence honest assessment>",\n'
      '  "keywordsFound": ["<keyword>"],\n'
      '  "keywordsMissing": ["<keyword>"],\n'
      '  "strengths": ["<specific strength>"],\n'
      '  "weaknesses": ["<specific weakness>"],\n'
      '  "quickWins": ["<one actionable fix>"]\n'
      '}\n\n'
      'Scoring criteria:\n'
      '- Keyword match with JD (30%)\n'
      '- Quantified achievements — numbers, percentages, impact (25%)\n'
      '- Relevant experience depth (20%)\n'
      '- CV structure and ATS parseability (15%)\n'
      '- Summary/objective quality (10%)\n'
      'Be honest. A weak CV should score 30-45, not 70.';

    try {
      final res = await CloudFunctionService.callClaude(
        model: 'claude-haiku-4-5-20251001',
        maxTokens: 600,
        messages: [{'role': 'user', 'content': prompt}],
      );
      final raw   = CloudFunctionService.extractText(res);
      final clean = raw.replaceAll('`json','').replaceAll('`','').trim();
      final data  = jsonDecode(clean) as Map<String, dynamic>;
      return ATSScore.fromJson(data);
    } catch (_) {}
    return ATSScore.failed();
  }

  /// Scores the ORIGINAL and the REVAMPED CV together, in one request,
  /// against the same rubric - so the before/after numbers are measured
  /// the same way and the improvement shown is real. Returns null if
  /// scoring fails; callers then hide the comparison rather than show
  /// made-up numbers.
  static Future<({ATSScore before, ATSScore after})?> compare({
    required String originalCv,
    required String revampedCv,
    String jobTitle = '',
  }) async {
    final role = jobTitle.trim().isEmpty ? 'their target role' : '"$jobTitle"';
    final prompt =
      'You are an expert ATS (Applicant Tracking System) analyst. Score two '
      'versions of the same person\'s CV for $role, using EXACTLY the same '
      'rubric for both, as a recruiter\'s screening system would.\n\n'
      'ORIGINAL CV:\n$originalCv\n\n'
      'REVAMPED CV:\n$revampedCv\n\n'
      'Rubric (apply identically to both):\n'
      '- Relevant keywords and skills for the role (30%)\n'
      '- Quantified achievements - numbers, percentages, impact (25%)\n'
      '- Relevant experience depth and clarity (20%)\n'
      '- Structure and ATS parseability - clear sections, consistent dates (15%)\n'
      '- Summary/headline quality (10%)\n'
      'Be honest and consistent: a weak CV scores 30-45, a solid one 60-75, '
      'an excellent one 80+. Do not inflate the revamped score - only credit '
      'improvements that are actually present in its text.\n\n'
      'Return ONLY valid JSON with no markdown:\n'
      '{"before":{"score":<0-100>,"summary":"<1 sentence>"},'
      '"after":{"score":<0-100>,"summary":"<1 sentence>",'
      '"keywordsFound":["<keyword>"],"keywordsMissing":["<keyword>"],'
      '"strengths":["<specific strength>"],"quickWins":["<one actionable fix>"]}}';

    try {
      final res = await CloudFunctionService.callClaude(
        model: 'claude-haiku-4-5-20251001',
        maxTokens: 700,
        messages: [{'role': 'user', 'content': prompt}],
      );
      final raw   = CloudFunctionService.extractText(res);
      final clean = raw.replaceAll(RegExp(r'```[a-z]*'), '').replaceAll('```', '').trim();
      final data  = jsonDecode(clean) as Map<String, dynamic>;
      final b = Map<String, dynamic>.from(data['before'] as Map);
      final a = Map<String, dynamic>.from(data['after'] as Map);
      ATSScore build(Map<String, dynamic> j) {
        final s = (j['score'] as num).toInt().clamp(0, 100);
        return ATSScore.fromJson({...j, 'score': s, 'grade': gradeFor(s)});
      }
      return (before: build(b), after: build(a));
    } catch (_) {}
    return null;
  }

  static String gradeFor(int s) => s >= 85 ? 'EXCELLENT'
      : s >= 72 ? 'STRONG' : s >= 58 ? 'GOOD' : s >= 45 ? 'FAIR' : 'WEAK';
}

class ATSScore {
  final int          score;
  final String       grade;
  final String       summary;
  final List<String> keywordsFound;
  final List<String> keywordsMissing;
  final List<String> strengths;
  final List<String> weaknesses;
  final List<String> quickWins;
  final bool         failed;

  const ATSScore({
    required this.score,
    required this.grade,
    required this.summary,
    required this.keywordsFound,
    required this.keywordsMissing,
    required this.strengths,
    required this.weaknesses,
    required this.quickWins,
    this.failed = false,
  });

  factory ATSScore.fromJson(Map<String, dynamic> j) => ATSScore(
    score:           (j['score']   as num).toInt().clamp(0, 100),
    grade:           j['grade']    as String? ?? 'UNKNOWN',
    summary:         j['summary']  as String? ?? '',
    keywordsFound:   _list(j['keywordsFound']),
    keywordsMissing: _list(j['keywordsMissing']),
    strengths:       _list(j['strengths']),
    weaknesses:      _list(j['weaknesses']),
    quickWins:       _list(j['quickWins']),
  );

  factory ATSScore.failed() => const ATSScore(
    score: 0, grade: 'ERROR', summary: '',
    keywordsFound: [], keywordsMissing: [],
    strengths: [], weaknesses: [], quickWins: [],
    failed: true,
  );

  static List<String> _list(dynamic v) =>
    v == null ? [] : (v as List).map((e) => e.toString()).toList();

  Map<String, dynamic> toJson() => {
    'score':           score,
    'grade':           grade,
    'summary':         summary,
    'keywordsFound':   keywordsFound,
    'keywordsMissing': keywordsMissing,
    'strengths':       strengths,
    'weaknesses':      weaknesses,
    'quickWins':       quickWins,
  };
}
