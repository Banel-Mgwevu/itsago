import 'interviewer_controller.dart';
import 'interviewer_flags.dart';
import 'interviewer_renderer.dart';
import 'interviewer_state.dart';
import 'vector/vector_character.dart';
import 'vector/vector_interviewer.dart';

/// Builds the controller and renderer for an interview from the flags.
class InterviewerFactory {
  const InterviewerFactory._();

  static InterviewerController create({
    required InterviewerFlags flags,
    required String interviewStyle,
    int? seed,
  }) {
    final character = VectorCharacter.lizzy;
    final InterviewerRenderer renderer = switch (flags.renderer) {
      // The sprite engine arrives in Milestone 2; until then "sprite" uses
      // the vector renderer rather than failing.
      InterviewerRendererKind.vector || InterviewerRendererKind.sprite => VectorInterviewer(character),
    };
    return InterviewerController(
      renderer: renderer,
      name: character.name,
      style: InterviewerStyle.parse(interviewStyle),
      seed: seed ?? DateTime.now().millisecondsSinceEpoch,
    );
  }
}
