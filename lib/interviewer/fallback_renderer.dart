import 'package:flutter/widgets.dart';

import '../app_log.dart';
import 'interviewer_pose.dart';
import 'interviewer_renderer.dart';
import 'interviewer_state.dart';

/// Tries renderers in order until one initialises: e.g. the sprite pack,
/// then the vector interviewer. If all fail, [initialize] throws and the
/// controller switches the interview to voice-only.
///
/// Each failed candidate is disposed before the next is tried, so nothing
/// is left half-loaded.
class FallbackInterviewerRenderer extends InterviewerRenderer {
  FallbackInterviewerRenderer(List<InterviewerRenderer Function()> candidates, {this.onFallback})
      : _plan = (() async => candidates);

  /// Decides the candidates when [initialize] runs (e.g. after reading the
  /// user's saved character choice).
  FallbackInterviewerRenderer.planned(Future<List<InterviewerRenderer Function()>> Function() plan, {this.onFallback})
      : _plan = plan;

  final Future<List<InterviewerRenderer Function()>> Function() _plan;

  /// Called for each candidate that failed before another took over
  /// (failed kind, error). For monitoring; must not throw.
  final void Function(String failedKind, Object error)? onFallback;

  InterviewerRenderer? _active;
  bool _disposed = false;

  /// The renderer actually drawing (null until initialised).
  InterviewerRenderer? get active => _active;

  @override
  String get kind => _active?.kind ?? 'pending';

  @override
  String? get characterId => _active?.characterId;

  @override
  String? get characterName => _active?.characterName;

  @override
  Future<void> initialize() async {
    if (_disposed) throw InterviewerRendererException('renderer already disposed');
    if (_active != null) return;
    final candidates = await _plan();
    if (_disposed) throw InterviewerRendererException('renderer disposed while loading');
    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final r = candidates[i]();
      try {
        await r.initialize();
        if (_disposed) {
          r.dispose();
          throw InterviewerRendererException('renderer disposed while loading');
        }
        r.onFailure = (e, s) => onFailure?.call(e, s);
        _active = r;
        return;
      } catch (e) {
        try {
          r.dispose();
        } catch (_) {}
        if (_disposed) rethrow;
        lastError = e;
        if (i < candidates.length - 1) {
          appLog('Interviewer: ${r.kind} renderer failed, trying the next one - $e');
          try {
            onFallback?.call(r.kind, e);
          } catch (_) {}
        }
      }
    }
    throw InterviewerRendererException('no renderer could start', cause: lastError);
  }

  @override
  Widget build(BuildContext context, InterviewerPose pose, Listenable frame) {
    final r = _active;
    if (r == null) throw StateError('FallbackInterviewerRenderer.build before initialize');
    return r.build(context, pose, frame);
  }

  @override
  void onStateChanged(InterviewerState state) => _active?.onStateChanged(state);

  @override
  void dispose() {
    _disposed = true;
    _active?.dispose();
    _active = null;
  }
}
