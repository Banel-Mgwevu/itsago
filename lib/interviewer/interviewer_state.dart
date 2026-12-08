/// What the interviewer is doing. Owned by [InterviewerStateMachine].
enum InterviewerState { connecting, idle, speaking, listening, thinking, goodbye, error }

/// Interview style chosen by the candidate. Changes the interviewer's
/// demeanour, never the interview itself.
enum InterviewerStyle {
  friendly,
  neutral,
  pressure;

  /// Parses the app's existing style strings ('friendly' | 'neutral' |
  /// 'pressure'). Unknown values fall back to [friendly], the app default.
  static InterviewerStyle parse(String? raw) => switch (raw?.trim().toLowerCase()) {
        'neutral' => InterviewerStyle.neutral,
        'pressure' => InterviewerStyle.pressure,
        _ => InterviewerStyle.friendly,
      };
}
