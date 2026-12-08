import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/progress_service.dart';

Map<String, dynamic> _r(num? conf,
        {bool scored = true, int fillers = 0, int words = 0, num wps = 0, String q = 'Q'}) =>
    {
      'question': q,
      'confidence': conf,
      'scored': scored,
      'fillerWords': List.filled(fillers, 'um'),
      'wordCount': words,
      'wordsPerSecond': wps,
      'sentiment': 'neutral',
    };

void main() {
  group('ProgressService.summarise', () {
    test('averages scored answers only, totals everything', () {
      final s = ProgressService.summarise([
        _r(80, fillers: 2, words: 100, wps: 2.0),
        _r(60, fillers: 1, words: 50, wps: 3.0),
        _r(0, scored: false, fillers: 0, words: 10, wps: 1.0),
      ]);
      expect(s.avgConfidence, 70);
      expect(s.totalFillers, 3);
      expect(s.totalWords, 160);
      expect(s.avgWordsPerSecond, closeTo(2.0, 1e-9));
      expect(s.questions.length, 3);
      expect(s.questions[2]['confidence'], isNull);
      expect(s.questions[2]['scored'], isFalse);
      expect(s.questions[0]['fillers'], 2);
    });

    test('no answers: zeros, never NaN', () {
      final s = ProgressService.summarise([]);
      expect(s.avgConfidence, 0);
      expect(s.avgWordsPerSecond, 0);
      expect(s.avgWordsPerSecond.isNaN, isFalse);
    });

    test('missing or malformed fields count as zero instead of crashing', () {
      final s = ProgressService.summarise([
        {'question': 'Q1', 'scored': true},
        {'question': 'Q2', 'confidence': 'high', 'fillerWords': null, 'wordCount': 3.0, 'wordsPerSecond': null},
        _r(90, words: 20, wps: 2),
      ]);
      expect(s.avgConfidence, closeTo(30, 1e-9)); // (0 + 0 + 90) / 3 scored
      expect(s.totalWords, 23);
      expect(s.totalFillers, 0);
    });
  });

  group('ProgressService.statsFrom', () {
    test('empty history', () {
      final st = ProgressService.statsFrom([]);
      expect(st['total'], 0);
      expect(st['avgConf'], 0.0);
      expect(st['trend'], isEmpty);
    });

    test('average, best, trend (oldest first) and recent sessions', () {
      // Newest first, as Firestore returns them.
      final sessions = [
        for (var i = 0; i < 12; i++) {'overallConfidence': 50 + i, 'totalFillers': i},
      ];
      final st = ProgressService.statsFrom(sessions);
      expect(st['total'], 12);
      expect(st['best'], 61.0);
      expect(st['avgConf'], closeTo(55.5, 1e-9));
      expect((st['trend'] as List).length, 10);
      // The newest ten sessions, oldest of those first (so the chart ends on today).
      expect((st['trend'] as List).first, 59.0);
      expect((st['trend'] as List).last, 50.0);
      expect((st['sessions'] as List).length, 5);
      expect(st['avgFillers'], closeTo(5.5, 1e-9));
    });

    test('sessions with missing numbers are tolerated', () {
      final st = ProgressService.statsFrom([
        {'overallConfidence': null},
        {'overallConfidence': 80, 'totalFillers': 2},
      ]);
      expect(st['best'], 80.0);
      expect(st['avgConf'], 40.0);
    });
  });
}
