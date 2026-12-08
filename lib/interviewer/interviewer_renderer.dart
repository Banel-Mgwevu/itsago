import 'package:flutter/widgets.dart';

import 'interviewer_pose.dart';
import 'interviewer_state.dart';

/// Thrown (or reported) when a renderer can't start or keep drawing.
class InterviewerRendererException implements Exception {
  InterviewerRendererException(this.message, {this.cause});
  final String message;
  final Object? cause;
  @override
  String toString() => 'InterviewerRendererException: $message${cause != null ? ' ($cause)' : ''}';
}

/// The rendering contract every interviewer look implements.
///
/// Renderers are presentation only. They never decide what the interviewer
/// does: the [InterviewerController] computes one [InterviewerPose] per
/// frame (state, expression, gaze, blink, head, mouth, wave), and the
/// renderer draws it. Speaking, listening, thinking, idle, expressions and
/// goodbye all reach the renderer through that pose, which keeps renderers
/// deterministic and interchangeable.
abstract class InterviewerRenderer {
  /// 'vector' or 'sprite' (matches the Remote Config value).
  String get kind;

  /// Character on screen once initialised (null if the renderer has no
  /// notion of characters or is not ready).
  String? get characterId => null;

  /// Display name of that character; the interviewer introduces herself
  /// with it.
  String? get characterName => null;

  /// Loads character data and assets. Throws [InterviewerRendererException]
  /// on failure. Must not leave resources half-allocated when it throws.
  Future<void> initialize();

  /// Builds the view. [frame] fires whenever [pose] has changed and a
  /// repaint is due. Called once; repaints must not rebuild widgets.
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame);

  /// Optional hook for renderers that switch sequences on state changes.
  void onStateChanged(InterviewerState state) {}

  /// Set by the controller. Call it (at most once is enough) if drawing
  /// fails after initialisation, e.g. an image failed to decode.
  void Function(Object error, StackTrace? stack)? onFailure;

  /// Releases images, pictures and caches. Safe to call more than once.
  void dispose();
}
