import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'dart:async';
import 'dart:math';
import 'app_theme.dart';
import 'celebration.dart';
import 'main.dart';
import 'main_menu_screen.dart';
import 'onboarding_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  /// Shortest time the splash is shown. Startup work (AppStartup.ready)
  /// runs in parallel from main(); the splash leaves when both are done.
  static const Duration minimumTime = Duration(milliseconds: 1400);

  /// One is picked at random on each launch.
  static const List<String> taglines = [
    'Your next job starts here.',
    'Practise today. Get hired tomorrow.',
    'Interview ready in minutes.',
    'Your career coach, in your pocket.',
  ];

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {

  /// Logo, name and background shapes ease in together (900 ms).
  late final AnimationController _introCtrl = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 900));
  /// The three loading dots.
  late final AnimationController _dotsCtrl = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 1200));

  late final Animation<double> _logoScale = Tween<double>(begin: 0.86, end: 1).animate(
    CurvedAnimation(parent: _introCtrl, curve: const Interval(0, 0.7, curve: Curves.easeOutBack)));
  late final Animation<double> _logoOpacity = CurvedAnimation(
    parent: _introCtrl, curve: const Interval(0, 0.5, curve: Curves.easeOut));
  late final Animation<double> _textOpacity = CurvedAnimation(
    parent: _introCtrl, curve: const Interval(0.3, 0.9, curve: Curves.easeOut));
  late final Animation<double> _textSlide = Tween<double>(begin: 16, end: 0).animate(
    CurvedAnimation(parent: _introCtrl, curve: const Interval(0.3, 0.9, curve: Curves.easeOutCubic)));
  late final Animation<double> _geoAnim = CurvedAnimation(
    parent: _introCtrl, curve: Curves.easeOut);

  final String _tagline =
      SplashScreen.taglines[Random().nextInt(SplashScreen.taglines.length)];
  final Future<void> _minimum = Future.delayed(SplashScreen.minimumTime);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (AppMotion.reduced(context)) {
      _introCtrl.value = 1;          // calm, static version
    } else {
      _introCtrl.forward();
      _dotsCtrl.repeat();
    }
    // Real startup work runs alongside the animation; leave once both
    // the minimum time and the work are done.
    final boot = _prepare();
    boot.then<void>((_) {}, onError: (Object _) {}); // handled in _navigate
    _minimum.then((_) { if (mounted) _navigate(boot); });
  }

  Future<(List<CameraDescription>, User?)> _prepare() async {
    // Background startup (subscriptions, notifications, remote config).
    await AppStartup.ready.timeout(
        const Duration(seconds: 8), onTimeout: () {});
    final results = await Future.wait<Object?>([
      // A camera problem must not stop the app opening: the interview
      // re-scans and falls back to audio-only.
      availableCameras().catchError((_) => <CameraDescription>[]),
      // Wait for Firebase Auth to restore the saved session (fires as soon
      // as it's known, instead of guessing with a fixed delay).
      FirebaseAuth.instance.authStateChanges().first
          .timeout(const Duration(seconds: 3),
              onTimeout: () => FirebaseAuth.instance.currentUser),
    ]);
    return (results[0] as List<CameraDescription>, results[1] as User?);
  }

  Future<void> _navigate(Future<(List<CameraDescription>, User?)> boot) async {
    try {
      final (cameras, user) = await boot;
      if (!mounted) return;
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        pageBuilder: (_, __, ___) => user != null
            ? MainMenuScreen(cameras: cameras)
            : OnboardingScreen(cameras: cameras),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 400)));
    } catch (e, st) {
      try {
        FirebaseCrashlytics.instance.recordError(e, st, reason: 'splash navigation failed', fatal: false);
      } catch (_) {}
      if (mounted) {
        Navigator.of(context).pushReplacement(PageRouteBuilder(
        pageBuilder: (ctx, __, ___) => ErrorApp(
          message: "ITSAGO couldn't start. Check your connection and try again.",
          onRetry: () => Navigator.of(ctx).pushReplacement(
            MaterialPageRoute(builder: (_) => const SplashScreen()))),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
        transitionDuration: const Duration(milliseconds: 400)));
      }
    }
  }

  @override
  void dispose() {
    _introCtrl.dispose();
    _dotsCtrl.dispose();
    super.dispose();
  }

  Widget _logo() => Container(
    width: 110, height: 110,
    decoration: const BoxDecoration(
      color: AppColors.white,
      border: AppBorders.ink3,
      boxShadow: [AppShadows.hard5]),
    child: Stack(children: [
      // Amber block, bottom left
      Positioned(bottom: 0, left: 0,
        child: Container(width: 36, height: 36, color: AppColors.amber)),
      // Red dot, top right
      Positioned(top: 14, right: 14,
        child: Container(width: 16, height: 16,
          decoration: const BoxDecoration(color: AppColors.red, shape: BoxShape.circle))),
      // Blue dot, top left
      Positioned(top: 14, left: 14,
        child: Container(width: 8, height: 8,
          decoration: const BoxDecoration(color: AppColors.blue, shape: BoxShape.circle))),
      Center(child: Text('I',
        style: AppText.display.copyWith(fontSize: 46, letterSpacing: 2))),
    ]));

  Widget _dots() => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: List.generate(3, (i) {
      final v = (1 - ((_dotsCtrl.value - i * 0.2) % 1.0) * 2).abs().clamp(0.0, 1.0);
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        width: 7, height: 7,
        decoration: BoxDecoration(
          color: AppColors.inkAt(0.25 + (1 - v) * 0.6),
          shape: BoxShape.circle));
    }));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: AnimatedBuilder(
        animation: Listenable.merge([_introCtrl, _dotsCtrl]),
        builder: (_, __) => Stack(children: [
          // - Geometric background -
          // Red rule, top left
          Positioned(top: 72, left: 36,
            child: Opacity(opacity: _geoAnim.value,
              child: Container(width: 56 * _geoAnim.value, height: 4, color: AppColors.red))),
          // Amber circle, top right bleed
          Positioned(top: -44, right: -44,
            child: Opacity(opacity: _geoAnim.value,
              child: Container(width: 130, height: 130,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.amber.withValues(alpha: 0.18),
                  border: Border.all(color: AppColors.amber.withValues(alpha: 0.35), width: 1.5))))),
          // Blue rectangle, mid left
          Positioned(top: 220, left: -24,
            child: Opacity(opacity: _geoAnim.value,
              child: Container(width: 56, height: 14,
                color: AppColors.blue.withValues(alpha: 0.25)))),
          // Red small dot, bottom left
          Positioned(bottom: 200, left: 52,
            child: Opacity(opacity: _geoAnim.value,
              child: Container(width: 8, height: 8,
                decoration: const BoxDecoration(color: AppColors.red, shape: BoxShape.circle)))),

          // - Content -
          SafeArea(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(children: [
              Expanded(child: Center(child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Opacity(opacity: _logoOpacity.value,
                    child: Transform.scale(scale: _logoScale.value, child: _logo())),
                  const SizedBox(height: 32),
                  Opacity(opacity: _textOpacity.value,
                    child: Transform.translate(
                      offset: Offset(0, _textSlide.value),
                      child: Column(children: [
                        Text('ITSAGO',
                          style: AppText.display.copyWith(letterSpacing: 7, fontSize: 40)),
                        const SizedBox(height: 10),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(width: 32, height: 3, color: AppColors.red),
                          Container(width: 32, height: 3, color: AppColors.amber),
                          Container(width: 32, height: 3, color: AppColors.blue),
                        ]),
                        const SizedBox(height: 12),
                        Text('AI INTERVIEW PREP',
                          style: AppText.label.copyWith(color: AppColors.ink, fontSize: 10)),
                      ]))),
                ])))),

              // - Bottom: tagline, origin, loading dots -
              Opacity(opacity: _textOpacity.value,
                child: Semantics(
                  container: true,
                  label: 'Loading. $_tagline Made in South Africa.',
                  excludeSemantics: true,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_tagline,
                      textAlign: TextAlign.center,
                      style: AppText.body.copyWith(
                        color: AppColors.ink,
                        fontWeight: FontWeight.w700,
                        height: 1.3)),
                    const SizedBox(height: 6),
                    Text('Made in South Africa 🇿🇦',
                      textAlign: TextAlign.center,
                      style: AppText.caption.copyWith(color: AppColors.inkAt(0.8))),
                    const SizedBox(height: 16),
                    _dots(),
                    const SizedBox(height: 28),
                  ]))),
            ]))),
        ]),
      ),
    );
  }
}
