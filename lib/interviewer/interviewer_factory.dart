import 'interviewer_characters.dart';
import 'fallback_renderer.dart';
import 'interviewer_controller.dart';
import 'interviewer_flags.dart';
import 'interviewer_monitor.dart';
import 'interviewer_renderer.dart';
import 'interviewer_state.dart';
import 'sprite/sprite_interviewer.dart';
import 'vector/vector_interviewer.dart';

/// Builds the controller and renderer for an interview from the flags.
///
/// - `vector` (default): the built-in vector Lizzy.
/// - `sprite`: the user's chosen character pack (or the first valid one),
///   falling back to vector Lizzy if the pack is missing or broken. If
///   that fails too, the controller reports a failure and the interview
///   continues voice-only.
class InterviewerFactory {
  const InterviewerFactory._();

  static InterviewerController create({
    required InterviewerFlags flags,
    required String interviewStyle,
    int? seed,
    InterviewerCharacters? characters,
    void Function(String failedKind, Object error)? onFallback,
    InterviewerMonitor monitor = const NoopInterviewerMonitor(),
  }) {
    void fellBack(String kind, Object e) {
      monitor.nonFatal('pack_failed', e);
      monitor.fallback(kind, 'vector', 'pack_failed');
      onFallback?.call(kind, e);
    }

    const builtIn = InterviewerCharacters.builtIn;
    final InterviewerRenderer renderer;
    switch (flags.renderer) {
      case InterviewerRendererKind.vector:
        renderer = VectorInterviewer(builtIn);
      case InterviewerRendererKind.sprite:
        final chars = characters ?? InterviewerCharacters(flags: flags);
        renderer = FallbackInterviewerRenderer.planned(() async {
          final selected = await chars.selectedId();
          InterviewerRenderer vector() => VectorInterviewer(builtIn);
          if (selected == builtIn.id) return [vector];
          return [() => SpriteInterviewer(loader: chars.loader, preferredId: selected), vector];
        }, onFallback: fellBack);
    }
    return InterviewerController(
      renderer: renderer,
      name: builtIn.name,
      style: InterviewerStyle.parse(interviewStyle),
      seed: seed ?? DateTime.now().millisecondsSinceEpoch,
      monitor: monitor,
    );
  }
}
