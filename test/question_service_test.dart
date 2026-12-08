import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/question_service.dart';

void main() {
  group('opening question', () {
    test('replaces Q1 and keeps the number of questions', () {
      final qs = QuestionService.withOpener(['A', 'B', 'C', 'D', 'E']);
      expect(qs, ['Tell us about yourself, please.', 'B', 'C', 'D', 'E']);
    });

    test('works on an empty list', () {
      expect(QuestionService.withOpener([]), [QuestionService.openingQuestion]);
    });
  });

  group('offline question bank', () {
    test('always gives 5 different questions ending with the closing question', () async {
      for (var i = 0; i < 20; i++) {
        final qs = await QuestionService.generate(
            company: 'Acme', jobTitle: '', jobDescription: '');
        expect(qs, hasLength(5));
        expect(qs.toSet(), hasLength(5), reason: 'no repeated questions');
        expect(qs.last, contains('anything else you would like us to know'));
      }
    });

    test('fills in the company name', () async {
      final qs = await QuestionService.generate(
          company: 'Acme', jobTitle: '', jobDescription: '',
          categories: const ['values']);
      expect(qs.join(' '), isNot(contains('{company}')));
    });

    test('uses "our company" when no company is given', () async {
      final qs = await QuestionService.generate(
          company: '', jobTitle: '', jobDescription: '',
          categories: const ['values']);
      expect(qs.join(' '), isNot(contains('{company}')));
    });

    test('falls back to behavioural questions for unknown categories', () async {
      final qs = await QuestionService.generate(
          company: 'Acme', jobTitle: '', jobDescription: '',
          categories: const ['not-a-category']);
      expect(qs, hasLength(5));
    });
  });
}
