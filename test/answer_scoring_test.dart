import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/answer_scoring.dart';

void main() {
  group('fillers', () {
    test('finds single-word fillers, ignoring case and punctuation', () {
      expect(AnswerScoring.fillers('Um, I basically, UH, led the team.'),
          ['um', 'basically', 'uh']);
    });

    test('counts the "you know" phrase (previously never matched)', () {
      expect(AnswerScoring.fillers('It was, you know, hard. You know?'),
          ['you know', 'you know']);
    });

    test('clean answer has no fillers', () {
      expect(AnswerScoring.fillers('I delivered the project on time.'), isEmpty);
    });
  });

  group('sentiment', () {
    test('positive wording', () {
      final s = AnswerScoring.sentiment('I love this great team');
      expect(s.label, 'Positive');
      expect(s.score, closeTo(0.5, 1e-9)); // 2 positive words: 0.3 + 2 x 0.1
    });

    test('negative wording', () {
      expect(AnswerScoring.sentiment('it was a terrible problem').label, 'Negative');
    });

    test('neutral wording scores zero', () {
      final s = AnswerScoring.sentiment('I worked in finance');
      expect(s.label, 'Neutral');
      expect(s.score, 0.0);
    });
  });

  group('no response', () {
    test('placeholders and very short answers count as no response', () {
      expect(AnswerScoring.isNoResponse('[NO RESPONSE - SILENT]'), isTrue);
      expect(AnswerScoring.isNoResponse('yes ok'), isTrue);
      expect(AnswerScoring.isNoResponse('I led a team of five'), isFalse);
    });
  });

  group('voice', () {
    test('a full answer at a natural pace with no fillers scores high', () {
      // 120 words in 60s = 2 words/sec.
      expect(AnswerScoring.voice(words: 120, fillers: 0, seconds: 60),
          closeTo(98.5, 1e-9));
    });

    test('a very short answer scores low', () {
      expect(AnswerScoring.voice(words: 5, fillers: 0, seconds: 30), lessThan(60));
    });

    test('heavy filler use lowers the score', () {
      final clean = AnswerScoring.voice(words: 100, fillers: 0, seconds: 50);
      final filler = AnswerScoring.voice(words: 100, fillers: 20, seconds: 50);
      expect(filler, lessThan(clean));
    });
  });

  group('posture and tone', () {
    test('face lost warnings reduce presence, never below 0', () {
      expect(AnswerScoring.posture(faceDetected: true, faceWarnings: 0), 88);
      expect(AnswerScoring.posture(faceDetected: true, faceWarnings: 2), 68);
      expect(AnswerScoring.posture(faceDetected: false, faceWarnings: 10), 0);
    });

    test('tone stays within 30-95', () {
      expect(AnswerScoring.tone(0), 62);
      expect(AnswerScoring.tone(5), 95);
      expect(AnswerScoring.tone(-5), 30);
    });
  });

  group('blend', () {
    double blend({required double content, bool noResponse = false}) =>
        AnswerScoring.blend(
          content: content, voice: 100, posture: 100, eye: 100, tone: 95,
          noResponse: noResponse,
        );

    test('content counts most', () {
      expect(blend(content: 90), closeTo(92.25, 1e-9));
    });

    test('no response is capped at 8 however good the delivery', () {
      expect(blend(content: 90, noResponse: true), 8);
    });

    test('weak content caps the score so delivery cannot rescue it', () {
      expect(blend(content: 10), lessThanOrEqualTo(15));
      expect(blend(content: 25), lessThanOrEqualTo(32));
    });

    test('score never exceeds 96', () {
      expect(blend(content: 100), lessThanOrEqualTo(96));
    });
  });

  test('emotion labels follow the score bands', () {
    expect(AnswerScoring.emotionFor(90), 'Very Confident');
    expect(AnswerScoring.emotionFor(75), 'Confident');
    expect(AnswerScoring.emotionFor(65), 'Composed');
    expect(AnswerScoring.emotionFor(55), 'Neutral');
    expect(AnswerScoring.emotionFor(40), 'Nervous');
    expect(AnswerScoring.emotionFor(10), 'Very Nervous');
  });
}
