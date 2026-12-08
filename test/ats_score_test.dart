import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/ats_scoring_service.dart';

void main() {
  test('grade bands', () {
    expect(ATSScoringService.gradeFor(90), 'EXCELLENT');
    expect(ATSScoringService.gradeFor(75), 'STRONG');
    expect(ATSScoringService.gradeFor(60), 'GOOD');
    expect(ATSScoringService.gradeFor(50), 'FAIR');
    expect(ATSScoringService.gradeFor(20), 'WEAK');
  });

  test('fromJson clamps the score to 0-100 and tolerates missing lists', () {
    final s = ATSScore.fromJson({'score': 140, 'grade': 'STRONG'});
    expect(s.score, 100);
    expect(s.keywordsFound, isEmpty);
    expect(s.failed, isFalse);
  });

  test('round-trips through JSON (as saved to My CVs)', () {
    final s = ATSScore.fromJson({
      'score': 72, 'grade': 'STRONG', 'summary': 'Solid',
      'keywordsFound': ['Excel'], 'keywordsMissing': ['SQL'],
      'strengths': ['Clear'], 'weaknesses': [], 'quickWins': ['Add numbers'],
    });
    final back = ATSScore.fromJson(s.toJson());
    expect(back.score, 72);
    expect(back.keywordsFound, ['Excel']);
    expect(back.quickWins, ['Add numbers']);
  });

  test('a failed score is marked failed (UI hides it)', () {
    expect(ATSScore.failed().failed, isTrue);
  });
}
