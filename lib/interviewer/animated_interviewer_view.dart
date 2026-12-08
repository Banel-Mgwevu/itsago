import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import 'interviewer_controller.dart';
import 'interviewer_state.dart';

/// Hosts an [InterviewerController]'s renderer: owns the single ticker,
/// pauses it when the app is backgrounded or the route is hidden, follows
/// the system reduce-motion setting, and isolates repaints in a
/// RepaintBoundary so the interview screen never rebuilds per frame.
class AnimatedInterviewerView extends StatefulWidget {
  const AnimatedInterviewerView({super.key, required this.controller});
  final InterviewerController controller;

  @override
  State<AnimatedInterviewerView> createState() => _AnimatedInterviewerViewState();

  /// What a screen reader announces when the interviewer enters [s].
  static String? announcementFor(InterviewerState s, String name) => switch (s) {
        InterviewerState.listening => 'Your turn to answer. $name is listening.',
        InterviewerState.thinking => '$name is thinking.',
        InterviewerState.goodbye => '$name is saying goodbye.',
        InterviewerState.error => 'Video interviewer unavailable. Continuing with voice.',
        _ => null,
      };
}

class _AnimatedInterviewerViewState extends State<AnimatedInterviewerView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_onTick);
  Duration _last = Duration.zero;
  Widget? _rendered;

  InterviewerController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.state.addListener(_onState);
    _ticker.start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!_c.isDisposed) _c.reduceMotion = reduce;
  }

  @override
  void didUpdateWidget(AnimatedInterviewerView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _rendered = null;
      if (!old.controller.isDisposed) old.controller.state.removeListener(_onState);
      widget.controller.state.addListener(_onState);
    }
  }

  void _onTick(Duration elapsed) {
    final dt = elapsed - _last;
    _last = elapsed;
    if (_c.isDisposed) {
      _ticker.stop();
      return;
    }
    try {
      _c.tick(dt);
    } catch (e, s) {
      // Never let an animation error escape into the interview.
      _ticker.stop();
      _c.reportFailure('lifecycle', e, s);
    }
  }

  InterviewerState? _announced;

  /// Screen readers hear whose turn it is. Speaking is not announced: the
  /// interviewer's own voice is already playing, and an announcement would
  /// talk over her.
  void _onState() {
    if (_c.isDisposed || !mounted) return;
    final s = _c.state.value;
    final msg = AnimatedInterviewerView.announcementFor(s, _c.name);
    if (msg == null || s == _announced) return;
    _announced = s;
    final view = View.maybeOf(context);
    if (view != null) SemanticsService.sendAnnouncement(view, msg, Directionality.maybeOf(context) ?? TextDirection.ltr);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_ticker.isActive && !_c.isDisposed) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_ticker.isActive) _ticker.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!_c.isDisposed) _c.state.removeListener(_onState);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _rendered ??= RepaintBoundary(child: _c.renderer.build(context, _c.pose, _c.frame));
    return ValueListenableBuilder<InterviewerState>(
      valueListenable: _c.state,
      child: _rendered,
      builder: (_, s, child) => Semantics(
        label: 'Interviewer ${_c.name}, ${_describe(s)}',
        image: true,
        child: ExcludeSemantics(child: child),
      ),
    );
  }

  static String _describe(InterviewerState s) => switch (s) {
        InterviewerState.connecting => 'joining',
        InterviewerState.idle => 'waiting',
        InterviewerState.speaking => 'speaking',
        InterviewerState.listening => 'listening to you',
        InterviewerState.thinking => 'thinking',
        InterviewerState.goodbye => 'saying goodbye',
        InterviewerState.error => 'unavailable',
      };
}
