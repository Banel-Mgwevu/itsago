import '../app_log.dart';
import 'interviewer_state.dart';

/// Deterministic interviewer state transitions.
///
/// Normal flow: connecting -> idle -> speaking -> listening -> thinking ->
/// speaking -> ... -> goodbye. Extra edges cover interruptions (the
/// interviewer speaking during the candidate's turn), retries (error ->
/// connecting) and recoverable failures (any live state -> error).
///
/// Invalid transitions are ignored and logged; they never throw.
class InterviewerStateMachine {
  InterviewerStateMachine({InterviewerState initial = InterviewerState.connecting})
      : _state = initial;

  static const Map<InterviewerState, Set<InterviewerState>> transitions = {
    InterviewerState.connecting: {
      InterviewerState.idle,
      InterviewerState.error,
    },
    InterviewerState.idle: {
      InterviewerState.speaking,
      InterviewerState.listening,
      InterviewerState.thinking,
      InterviewerState.goodbye,
      InterviewerState.error,
    },
    InterviewerState.speaking: {
      InterviewerState.idle,
      InterviewerState.listening,
      InterviewerState.thinking,
      InterviewerState.goodbye,
      InterviewerState.error,
    },
    InterviewerState.listening: {
      InterviewerState.speaking, // interviewer interjects during the answer
      InterviewerState.thinking,
      InterviewerState.idle,
      InterviewerState.goodbye,
      InterviewerState.error,
    },
    InterviewerState.thinking: {
      InterviewerState.speaking,
      InterviewerState.listening,
      InterviewerState.idle,
      InterviewerState.goodbye,
      InterviewerState.error,
    },
    // Terminal: the interview is over.
    InterviewerState.goodbye: {},
    // Recoverable: a retry starts connecting again.
    InterviewerState.error: {InterviewerState.connecting},
  };

  InterviewerState _state;
  InterviewerState get state => _state;

  /// Number of rejected transitions (useful for diagnostics and tests).
  int rejectedCount = 0;

  bool canTransition(InterviewerState to) => transitions[_state]!.contains(to);

  /// Moves to [to]. Returns true if the state changed. Re-entering the
  /// current state is a silent no-op (returns false, not counted as invalid).
  bool transition(InterviewerState to) {
    if (to == _state) return false;
    if (!canTransition(to)) {
      rejectedCount++;
      appLog('Interviewer: ignored invalid transition ${_state.name} -> ${to.name}');
      return false;
    }
    _state = to;
    return true;
  }
}
