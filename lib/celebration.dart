import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';

/// Motion settings shared by the celebrations.
class AppMotion {
  AppMotion._();

  /// True when the person asked the system to reduce or remove motion
  /// (Android "Remove animations", iOS "Reduce Motion"). Celebrations then
  /// show a calm, static version.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) == true ||
      WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.reduceMotion;

  /// A light haptic tap. Never throws.
  static void tap() {
    HapticFeedback.lightImpact().catchError((_) {});
  }
}

/// "1st", "2nd", "3rd", "4th", "11th", "22nd"...
String ordinal(int n) {
  final mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 13) return '${n}th';
  switch (n % 10) {
    case 1: return '${n}st';
    case 2: return '${n}nd';
    case 3: return '${n}rd';
    default: return '${n}th';
  }
}

enum CelebrationTier { strong, good, needsWork }

/// What to show when an interview is finished. Uses the overall score the
/// results screen already shows; scoring itself is not changed.
class InterviewCelebration {
  final CelebrationTier tier;
  final bool personalBest;

  /// This interview's number (1 = first). Null when history couldn't load.
  final int? practiceNumber;

  const InterviewCelebration._(this.tier, this.personalBest, this.practiceNumber);

  /// Same bands as the results screen colours: blue from 75, GOOD from 55.
  static const double strongFrom = 75;
  static const double goodFrom = 55;

  /// [previousCount]/[previousBest] describe sessions saved before this one
  /// (null if they couldn't be loaded, e.g. offline).
  factory InterviewCelebration.from({
    required double score,
    int? previousCount,
    double? previousBest,
  }) {
    final tier = score >= strongFrom
        ? CelebrationTier.strong
        : score >= goodFrom ? CelebrationTier.good : CelebrationTier.needsWork;
    final pb = (previousCount ?? 0) > 0 &&
        previousBest != null &&
        score.round() > previousBest.round();
    return InterviewCelebration._(
        tier, pb, previousCount == null ? null : previousCount + 1);
  }

  bool get confetti => tier != CelebrationTier.needsWork;

  String get headline => switch (tier) {
        CelebrationTier.strong => 'Yoh, you nailed it! 🎉',
        CelebrationTier.good => "Great job, you're getting sharper!",
        CelebrationTier.needsWork =>
          'Well done for finishing! Every practice gets you closer.',
      };

  /// "That's your 5th practice interview 💪", from the 3rd interview on.
  String? get progressLine {
    final n = practiceNumber;
    if (n == null || n < 3) return null;
    return "That's your ${ordinal(n)} practice interview 💪";
  }
}

/// A one-off confetti burst over whatever is below it. Never takes taps,
/// removes itself after [duration], and draws nothing when motion is
/// reduced.
class ConfettiBurst extends StatefulWidget {
  const ConfettiBurst({
    super.key,
    this.duration = const Duration(milliseconds: 1500),
    this.particles = 60,
    this.seed,
    this.onDone,
  });

  final Duration duration;
  final int particles;
  final int? seed;
  final VoidCallback? onDone;

  static const colors = [AppColors.red, AppColors.amber, AppColors.blue, AppColors.ink];

  @override
  State<ConfettiBurst> createState() => _ConfettiBurstState();
}

class _Particle {
  _Particle(Random r)
      : x = 0.15 + r.nextDouble() * 0.7,
        vx = (r.nextDouble() - 0.5) * 0.9,
        vy = -(0.55 + r.nextDouble() * 0.65),
        spin = (r.nextDouble() - 0.5) * 14,
        size = 5 + r.nextDouble() * 5,
        color = ConfettiBurst.colors[r.nextInt(ConfettiBurst.colors.length)],
        round = r.nextBool();
  final double x, vx, vy, spin, size;
  final Color color;
  final bool round;
}

class _ConfettiBurstState extends State<ConfettiBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: widget.duration);
  late final List<_Particle> _ps;

  @override
  void initState() {
    super.initState();
    final r = Random(widget.seed);
    _ps = List.generate(widget.particles, (_) => _Particle(r));
    _c.forward().whenComplete(() => widget.onDone?.call());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.reduced(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _ConfettiPainter(_ps, _c),
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.ps, this.t) : super(repaint: t);
  final List<_Particle> ps;
  final Animation<double> t;
  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v <= 0 || v >= 1) return;
    final fade = v < 0.75 ? 1.0 : (1 - v) / 0.25;
    for (final p in ps) {
      // Launch from just above the middle, then fall with gravity.
      final x = (p.x + p.vx * v) * size.width;
      final y = size.height * (0.38 + p.vy * v + 1.25 * v * v);
      _paint.color = p.color.withValues(alpha: fade);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.spin * v);
      if (p.round) {
        canvas.drawCircle(Offset.zero, p.size / 2.4, _paint);
      } else {
        canvas.drawRect(
            Rect.fromCenter(center: Offset.zero, width: p.size, height: p.size * 0.5),
            _paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => false;
}

/// The banner at the top of the interview results: headline, an optional
/// "New personal best!" badge and progress line. Pops in once (600 ms), or
/// appears still when motion is reduced.
class CelebrationBanner extends StatefulWidget {
  const CelebrationBanner({super.key, required this.celebration});
  final InterviewCelebration celebration;

  @override
  State<CelebrationBanner> createState() => _CelebrationBannerState();
}

class _CelebrationBannerState extends State<CelebrationBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.celebration;
    final needsWork = c.tier == CelebrationTier.needsWork;
    final accent = switch (c.tier) {
      CelebrationTier.strong => AppColors.blue,
      CelebrationTier.good => AppColors.amber,
      CelebrationTier.needsWork => AppColors.ink,
    };
    final pop = CurvedAnimation(parent: _c, curve: Curves.easeOutBack);
    final fade = CurvedAnimation(parent: _c, curve: const Interval(0, 0.6, curve: Curves.easeOut));
    return Semantics(
      container: true,
      liveRegion: true,
      child: FadeTransition(
        opacity: fade,
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.white,
            border: Border.all(color: accent, width: 2),
            boxShadow: const [AppShadows.hard3]),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ScaleTransition(
              scale: pop,
              child: Container(
                width: 40, height: 40,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                child: Icon(
                  needsWork ? Icons.check_rounded : Icons.celebration_rounded,
                  color: Colors.white, size: 22))),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.headline, style: AppText.title.copyWith(color: AppColors.ink, height: 1.3)),
              if (c.personalBest) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  color: AppColors.amber,
                  child: Text('New personal best!',
                    style: AppText.label.copyWith(color: AppColors.ink))),
              ],
              if (c.progressLine != null) ...[
                const SizedBox(height: 6),
                Text(c.progressLine!, style: AppText.caption.copyWith(color: AppColors.ink)),
              ],
            ])),
          ]),
        ),
      ),
    );
  }
}
