import 'dart:math';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'celebration.dart';

/// Shown once when a CV revamp finishes with a before and after ATS score.
/// Only uses the two scores the app already calculated. "View my new CV"
/// returns to the existing design, download and share screen.
class CvGlowUpScreen extends StatefulWidget {
  const CvGlowUpScreen({
    super.key,
    required this.before,
    required this.after,
    this.tips = const [],
  });

  final int before;
  final int after;

  /// "Quick wins" from the after-score, shown when there's no improvement.
  final List<String> tips;

  /// Confetti from this many points up.
  static const int confettiFrom = 10;

  int get gain => after - before;

  /// Main message under the "+X points" label.
  String get message {
    if (gain >= confettiFrom) {
      return 'Your CV is now more likely to get past screening software.';
    }
    if (gain > 0) return 'Nice improvement, every point counts.';
    return 'Your CV was already in good shape. We polished the wording and '
        'layout, and both versions were scored the same way.';
  }

  @override
  State<CvGlowUpScreen> createState() => _CvGlowUpScreenState();
}

class _CvGlowUpScreenState extends State<CvGlowUpScreen>
    with SingleTickerProviderStateMixin {
  // 300 ms showing the before score, then the count-up: 1.7 s in total.
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1700));
  bool _started = false;
  bool _confetti = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (AppMotion.reduced(context)) {
      _c.value = 1;
      return;
    }
    _c.forward().whenComplete(() {
      if (!mounted) return;
      if (widget.gain >= CvGlowUpScreen.confettiFrom) {
        setState(() => _confetti = true);
        AppMotion.tap();
      }
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final improved = widget.gain > 0;
    final count = CurvedAnimation(
        parent: _c, curve: const Interval(0.18, 1, curve: Curves.easeOutCubic));
    final labelIn = CurvedAnimation(
        parent: _c, curve: const Interval(0.8, 1, curve: Curves.easeOut));

    return Scaffold(
      backgroundColor: AppColors.ink,
      body: Stack(children: [
        SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight - 48),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Semantics(header: true, child: Text('YOUR CV GLOW-UP',
                style: AppText.label.copyWith(color: AppColors.amber, letterSpacing: 2))),
              const SizedBox(height: 24),
              AnimatedBuilder(
                animation: _c,
                builder: (_, __) {
                  final v = count.value;
                  final shown = (widget.before + (widget.after - widget.before) * v).round();
                  return Semantics(
                    label: 'ATS score went from ${widget.before} to ${widget.after}',
                    excludeSemantics: true,
                    child: SizedBox(width: 200, height: 200, child: CustomPaint(
                      painter: _RingPainter((shown / 100).clamp(0.0, 1.0)),
                      child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                        FittedBox(child: Text('$shown',
                          style: AppText.display.copyWith(color: Colors.white, fontSize: 56))),
                        Text('ATS SCORE', style: AppText.label.copyWith(color: Colors.white70)),
                      ])),
                    )),
                  );
                }),
              const SizedBox(height: 16),
              Text('Before: ${widget.before}   ·   After: ${widget.after}',
                textAlign: TextAlign.center,
                style: AppText.body.copyWith(color: Colors.white70)),
              const SizedBox(height: 20),
              FadeTransition(
                opacity: labelIn,
                child: Column(children: [
                  if (improved)
                    Text('+${widget.gain} points',
                      textAlign: TextAlign.center,
                      style: AppText.display.copyWith(color: AppColors.amber, fontSize: 40)),
                  const SizedBox(height: 8),
                  Text(widget.message,
                    textAlign: TextAlign.center,
                    style: AppText.body.copyWith(color: Colors.white, height: 1.4)),
                  if (!improved && widget.tips.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    ...widget.tips.take(3).map((t) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.tips_and_updates_rounded, color: AppColors.amber, size: 16),
                        const SizedBox(width: 8),
                        Expanded(child: Text(t,
                          style: AppText.body.copyWith(color: Colors.white70, height: 1.4))),
                      ]))),
                  ],
                ])),
              const SizedBox(height: 12),
              Text(AppWidgets.aiDisclaimerText,
                textAlign: TextAlign.center,
                style: AppText.caption.copyWith(color: Colors.white60, fontSize: 11)),
              const SizedBox(height: 24),
              SizedBox(width: double.infinity, child: AppWidgets.primaryButton(
                label: 'View my new CV',
                color: AppColors.blue,
                onTap: () => Navigator.of(context).pop())),
            ]),
          ),
        ))),
        if (_confetti)
          Positioned.fill(child: ConfettiBurst(
            onDone: () { if (mounted) setState(() => _confetti = false); })),
      ]),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction);
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = 14.0;
    final rect = Offset.zero & size;
    final r = rect.deflate(stroke / 2);
    canvas.drawArc(r, 0, 2 * pi, false, Paint()
      ..color = Colors.white12
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke);
    canvas.drawArc(r, -pi / 2, 2 * pi * fraction, false, Paint()
      ..color = AppColors.amber
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction;
}
