import 'app_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:camera/camera.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'cv_storage_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'firebase_options.dart';
import 'remote_config_service.dart';
import 'subscription_service.dart';
import 'app_theme.dart';
import 'splash_screen.dart';
import 'main_menu_screen.dart';
import 'notification_service.dart';

// ── Bauhaus Color Palette ────────────────────────────────
class BauhausColors {
  static const Color red      = Color(0xFFE51E2E);
  static const Color blue     = Color(0xFF1F4C96);
  static const Color yellow   = Color(0xFFFDCC0D);
  static const Color black    = Color(0xFF000000);
  static const Color white    = Color(0xFFFFFFFF);
  static const Color gray     = Color(0xFF808080);
  static const Color lightGray = Color(0xFFF5F5F5);
}

/// Startup work that doesn't need to block the first frame. The splash
/// screen shows immediately and waits on this before it navigates, so the
/// user sees the animated splash instead of a blank screen while it runs.
class AppStartup {
  static Future<void> ready = Future.value();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

    // Crash reporting: every uncaught Flutter and Dart error goes to
    // Firebase Console > Crashlytics. Off in debug so testing stays quiet.
    FirebaseCrashlytics.instance
        .setCrashlyticsCollectionEnabled(!kDebugMode)
        .catchError((_) {});
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      return true;
    };

    AppStartup.ready = _initInBackground();
    runApp(const ItagoApp());
  } catch (e) {
    runApp(const ErrorApp(message:
        "ITSAGO couldn't start. Check your connection and try again.", onRetry: main));
  }
}

Future<void> _initInBackground() async {
  try {
    // Enforce POPIA 30-day retention on startup
    CVStorageService.purgeExpired().catchError((_) {});

    // iOS keeps the Firebase login in the Keychain even after the app is
    // deleted. On the first launch after a fresh install, sign out so the
    // user starts clean (app preferences ARE wiped on uninstall).
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool('installed_before') ?? false)) {
        await FirebaseAuth.instance.signOut();
        await prefs.setBool('installed_before', true);
      }
    } catch (_) {}

    // Initialize in-app purchase / subscription handling. Wrapped so a
    // store-connection issue (e.g. no network, store unavailable) never
    // blocks the app from starting - PremiumStatus.isPremium() already
    // falls back to Firestore/local cache if this hasn't finished yet.
    try {
      await SubscriptionService().initialize();
    } catch (e) {
      if (kDebugMode) appLog('SubscriptionService init failed (non-fatal): $e');
    }

    // App Check is DISABLED for now. Its debug provider needs the printed
    // debug token registered in Firebase Console > App Check > Apps >
    // (this app) > Manage debug tokens before it will validate - without
    // that step it fails with "Too many attempts" on every call and
    // appears to be interfering with Cloud Function requests (including
    // transcription). Re-enable only after registering the token and
    // confirming Cloud Function calls still succeed with it active.
    //
    // try {
    //   await FirebaseAppCheck.instance.activate(
    //     androidProvider: kDebugMode
    //         ? AndroidProvider.debug
    //         : AndroidProvider.playIntegrity,
    //   );
    // } catch (e) {
    //   appLog('App Check activation failed (non-fatal): $e');
    // }

    tz.initializeTimeZones();
    // Remote config and notifications are independent - load together.
    await Future.wait([
      RemoteConfigService.init().catchError((_) {}),
      NotificationService().initialize()
          .then((_) => NotificationService().reschedule())
          .catchError((_) {}),
    ]);
  } catch (e) {
    // Nothing here is required to open the app - log and carry on.
    if (kDebugMode) appLog('Background startup step failed (non-fatal): $e');
    FirebaseCrashlytics.instance.recordError(e, null, fatal: false);
  }
}

class ItagoApp extends StatefulWidget {
  const ItagoApp({super.key});
  @override
  State<ItagoApp> createState() => _ItagoAppState();
}

class _ItagoAppState extends State<ItagoApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      NotificationService().onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ITSAGO - AI Interview Prep',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      // Respect the phone's text size, but cap it at 1.5x: beyond that the
      // poster-style headings and fixed-height buttons stop fitting on
      // small phones. (Video-call captions scale further on their own.)
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.5, child: child ?? const SizedBox.shrink()),
      home: const SplashScreen(),
    );
  }
}

// ── Error Screen ─────────────────────────────────────────
/// Shown if the app can't start. Users see a plain, friendly message and a
/// way to try again; the technical [message] is shown only in debug builds
/// (it goes to Crashlytics instead).
class ErrorApp extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const ErrorApp({super.key, required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      home: Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(child: Center(child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 64, height: 64,
              decoration: const BoxDecoration(color: AppColors.red,
                border: AppBorders.ink2, boxShadow: [AppShadows.hard3]),
              child: const Icon(Icons.wifi_off_rounded, size: 32, color: Colors.white)),
            const SizedBox(height: 20),
            Text('Eish, ITSAGO couldn\'t start', textAlign: TextAlign.center,
              style: AppText.headline.copyWith(fontSize: 22)),
            const SizedBox(height: 10),
            Text('Check your internet connection and try again. '
                'If it keeps happening, restart your phone.',
              textAlign: TextAlign.center, style: AppText.body),
            if (kDebugMode) ...[
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center, style: AppText.caption),
            ],
            if (onRetry != null) ...[
              const SizedBox(height: 24),
              AppWidgets.primaryButton(label: 'TRY AGAIN', onTap: onRetry, icon: Icons.refresh_rounded),
            ],
          ]))))),
    );
  }
}

// ── InterviewCoachApp — used by splash screen ─────────────
class InterviewCoachApp extends StatelessWidget {
  final List<CameraDescription> cameras;
  const InterviewCoachApp({super.key, required this.cameras});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ITSAGO - AI Interview Prep',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      home: MainMenuScreen(cameras: cameras),
    );
  }
}

// ── Upgrade modal stub — keeps other screens compiling ───
extension SubscriptionHelpers on BuildContext {
  Future<void> showUpgradeModalIfNeeded(List<CameraDescription> cameras) async {}
}






