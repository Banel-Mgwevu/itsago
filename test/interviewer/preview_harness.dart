import 'package:interviewai/interviewer/interviewer_controller.dart';
import 'package:interviewai/interviewer/interviewer_state.dart';
import 'package:interviewai/interviewer/speech_events.dart';
import 'package:interviewai/interviewer/vector/vector_character.dart';
import 'package:interviewai/interviewer/vector/vector_interviewer.dart';

/// Builds controllers posed in each state with a fixed seed and a fake
/// clock, so previews and golden images are deterministic.
class PreviewHarness {
  static const frame = Duration(microseconds: 16667);

  static void advance(InterviewerController c, double seconds) {
    final n = (seconds / (frame.inMicroseconds / 1e6)).round();
    for (var i = 0; i < n; i++) {
      c.tick(frame);
    }
  }

  static Future<InterviewerController> posed(
    String name, {
    InterviewerStyle style = InterviewerStyle.friendly,
    VectorCharacter character = VectorCharacter.lizzy,
    bool eyesOpen = true,
  }) async {
    final c = InterviewerController(
      renderer: VectorInterviewer(character),
      name: character.name,
      style: style,
      seed: 42,
    );
    await c.initialize();
    advance(c, 3.2); // settle after the welcome smile
    switch (name) {
      case 'idle':
        break;
      case 'speaking':
        c.onSpeechEvent(const SpeechRequested(1, 'Tell me about a time you solved a problem.'));
        c.onSpeechEvent(const SpeechStarted(1, 'Tell me about a time you solved a problem.', SpeechSource.cloudAudio,
            duration: Duration(milliseconds: 2600)));
        advance(c, 0.42); // mid-word, mouth open
      case 'listening':
        c.setCandidateTurn(true);
        advance(c, 2.0);
      case 'thinking':
        c.setCandidateTurn(true);
        advance(c, 1.0);
        c.setCandidateTurn(false);
        advance(c, 1.6);
      case 'goodbye':
        c.beginGoodbye();
        advance(c, 1.15); // mid-wave
    }
    if (eyesOpen) c.pose.blink = 0;
    return c;
  }
}
