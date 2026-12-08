import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';
import 'package:interviewai/interviewer/interviewer_state_machine.dart';

void main() {
  group('InterviewerStateMachine', () {
    test('starts connecting', () {
      expect(InterviewerStateMachine().state, InterviewerState.connecting);
    });

    test('normal interview flow is accepted', () {
      final m = InterviewerStateMachine();
      for (final s in [
        InterviewerState.idle,
        InterviewerState.speaking,
        InterviewerState.listening,
        InterviewerState.thinking,
        InterviewerState.speaking,
        InterviewerState.listening,
        InterviewerState.thinking,
        InterviewerState.goodbye,
      ]) {
        expect(m.transition(s), isTrue, reason: '-> ${s.name}');
        expect(m.state, s);
      }
      expect(m.rejectedCount, 0);
    });

    test('interviewer may interject while listening, then resume listening', () {
      final m = InterviewerStateMachine(initial: InterviewerState.listening);
      expect(m.transition(InterviewerState.speaking), isTrue);
      expect(m.transition(InterviewerState.listening), isTrue);
    });

    test('invalid transitions are ignored, counted and never throw', () {
      final m = InterviewerStateMachine();
      expect(m.transition(InterviewerState.speaking), isFalse); // connecting -> speaking
      expect(m.state, InterviewerState.connecting);
      expect(m.transition(InterviewerState.goodbye), isFalse);
      expect(m.rejectedCount, 2);
    });

    test('goodbye is terminal', () {
      final m = InterviewerStateMachine(initial: InterviewerState.goodbye);
      for (final s in InterviewerState.values) {
        if (s == InterviewerState.goodbye) continue;
        expect(m.transition(s), isFalse, reason: 'goodbye -> ${s.name}');
      }
      expect(m.state, InterviewerState.goodbye);
    });

    test('error is recoverable only by reconnecting', () {
      final m = InterviewerStateMachine(initial: InterviewerState.idle);
      expect(m.transition(InterviewerState.error), isTrue);
      expect(m.transition(InterviewerState.speaking), isFalse);
      expect(m.transition(InterviewerState.connecting), isTrue);
      expect(m.transition(InterviewerState.idle), isTrue);
    });

    test('every live state can fail into error', () {
      for (final s in [
        InterviewerState.connecting,
        InterviewerState.idle,
        InterviewerState.speaking,
        InterviewerState.listening,
        InterviewerState.thinking,
      ]) {
        expect(InterviewerStateMachine(initial: s).canTransition(InterviewerState.error), isTrue, reason: s.name);
      }
    });

    test('re-entering the same state is a silent no-op', () {
      final m = InterviewerStateMachine(initial: InterviewerState.idle);
      expect(m.transition(InterviewerState.idle), isFalse);
      expect(m.rejectedCount, 0);
    });

    test('style parsing falls back to friendly', () {
      expect(InterviewerStyle.parse('pressure'), InterviewerStyle.pressure);
      expect(InterviewerStyle.parse(' Neutral '), InterviewerStyle.neutral);
      expect(InterviewerStyle.parse('friendly'), InterviewerStyle.friendly);
      expect(InterviewerStyle.parse('bogus'), InterviewerStyle.friendly);
      expect(InterviewerStyle.parse(null), InterviewerStyle.friendly);
    });
  });
}
