import 'app_log.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz;
import 'package:permission_handler/permission_handler.dart';
import 'reminder_planner.dart';

/// Practice reminders. Local notifications only (no push server), planned
/// by [ReminderPlanner]: at most 3 a week, never 20:00-08:00, a pause
/// when they're ignored, and nothing at all when the person turns them
/// off in the menu or in system settings. Every reminder opens the screen
/// it mentions.
class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  /// Set once the person has been asked for permission (kept from the old
  /// version, so people who were already asked aren't asked again).
  static const String askedKey   = 'notification_permission_requested';
  /// The in-app switch (menu > Notifications). On by default.
  static const String enabledKey = 'reminders_enabled';
  static const String _sentKey     = 'reminders_scheduled_at';
  static const String _rotationKey = 'reminders_rotation';
  static const String _schemeKey   = 'reminders_scheme';
  static const String roleKey      = 'last_practice_role';
  static const String companyKey   = 'last_practice_company';

  static const String _channelId   = 'practice_reminders';
  /// Notification ids 100-103 are the planned reminders.
  static const int _firstId = 100;

  /// The route of a tapped reminder, for the main menu to open. Also set
  /// when a tap launched the app.
  final ValueNotifier<String?> tappedRoute = ValueNotifier<String?>(null);

  final FlutterLocalNotificationsPlugin _notif = FlutterLocalNotificationsPlugin();
  bool _isInitialized = false;

  // ── Init ─────────────────────────────────────────────────────

  Future<void> initialize() async {
    if (_isInitialized) return;
    tz.initializeTimeZones();
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      // Never ask on launch; we ask after the first finished interview.
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false));
    await _notif.initialize(settings,
        onDidReceiveNotificationResponse: _onTapped);
    _isInitialized = true;
    await _migrateOldScheme();
    await _createChannel();
    try {
      final launch = await _notif.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _handlePayload(launch!.notificationResponse?.payload);
      }
    } catch (_) {}
  }

  /// Version 1.0.7 and earlier scheduled daily notifications, score
  /// alerts and promo notifications on several channels. Cancel them all
  /// and remove the old channels once.
  Future<void> _migrateOldScheme() async {
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getInt(_schemeKey) ?? 1) >= 2) return;
    try {
      await _notif.cancelAll();
      if (Platform.isAndroid) {
        final a = _notif.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        for (final id in ['interview_reminders', 'comeback_channel', 'daily_motivation',
            'achievements', 'score_feedback']) {
          await a?.deleteNotificationChannel(id);
        }
      }
    } catch (_) {}
    await prefs.setInt(_schemeKey, 2);
  }

  Future<void> _createChannel() async {
    if (!Platform.isAndroid) return;
    await _notif
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(const AndroidNotificationChannel(
          _channelId, 'Practice reminders',
          description: 'Up to 3 a week, never at night',
          importance: Importance.defaultImportance));
  }

  // ── Settings & permission ───────────────────────────────────

  /// The in-app switch.
  Future<bool> userEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? true;
  }

  /// Whether the system lets this app show notifications.
  Future<bool> systemAllowed() async {
    try {
      if (Platform.isAndroid) {
        return (await Permission.notification.status).isGranted;
      }
      final ios = _notif.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      final p = await ios?.checkPermissions();
      return p?.isEnabled ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Reminders will actually be shown.
  Future<bool> isOn() async => await userEnabled() && await systemAllowed();

  /// Has the person been asked for permission yet?
  Future<bool> wasAsked() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(askedKey) ?? false;
  }

  /// Shows the system permission prompt (Android 13+, iOS). Returns
  /// whether notifications are now allowed.
  Future<bool> requestSystemPermission() async {
    if (!_isInitialized) await initialize();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(askedKey, true);
    try {
      if (Platform.isAndroid) {
        return (await Permission.notification.request()).isGranted;
      }
      final ios = _notif.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      return await ios?.requestPermissions(alert: true, badge: false, sound: true) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The person said "no thanks" to reminders before the system prompt.
  Future<void> declineReminders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(askedKey, true);
    await prefs.setBool(enabledKey, false);
    await reschedule();
  }

  /// The menu switch. Turning it on asks for permission if needed.
  /// Returns whether reminders are on afterwards.
  Future<bool> setEnabled(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, on);
    if (on && !await systemAllowed()) await requestSystemPermission();
    await reschedule();
    return isOn();
  }

  // ── Events from the app ─────────────────────────────────────

  /// The job title (and company, kept on the phone only) of the interview
  /// they just started, so a reminder can offer the same role again.
  Future<void> rememberPractice({String? role, String? company}) async {
    final prefs = await SharedPreferences.getInstance();
    final r = ReminderPlanner.cleanRole(role);
    if (r != null) await prefs.setString(roleKey, r);
    if ((company ?? '').trim().isNotEmpty) {
      await prefs.setString(companyKey, company!.trim());
    }
  }

  /// App opened or brought back: they're engaged, so plan afresh.
  Future<void> onAppResumed() => reschedule();

  /// An interview was finished.
  Future<void> onPractised() => reschedule();

  // ── Scheduling ──────────────────────────────────────────────

  /// Cancels pending reminders and plans the next ones (none if off).
  Future<void> reschedule() async {
    try {
      if (!_isInitialized) await initialize();
      for (var i = 0; i < 4; i++) {
        await _notif.cancel(_firstId + i);
      }
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      // Planned times already in the past were delivered.
      final sent = (prefs.getStringList(_sentKey) ?? const [])
          .map(DateTime.tryParse).whereType<DateTime>()
          .where((t) => t.isBefore(now) && now.difference(t).inDays < 8)
          .toList();
      if (!await isOn()) {
        await prefs.setStringList(_sentKey, sent.map((t) => t.toIso8601String()).toList());
        return;
      }
      final role = prefs.getString(roleKey);
      final rotation = prefs.getInt(_rotationKey) ?? 0;
      final plan = ReminderPlanner.plan(
          now: now, recentlySent: sent,
          hasRole: ReminderPlanner.cleanRole(role) != null, rotation: rotation);
      for (var i = 0; i < plan.length; i++) {
        final c = ReminderPlanner.copy(plan[i].kind, role: role);
        await _schedule(_firstId + i, c, plan[i].at);
      }
      await prefs.setInt(_rotationKey, rotation + 1);
      await prefs.setStringList(_sentKey,
          [...sent, ...plan.map((p) => p.at)].map((t) => t.toIso8601String()).toList());
    } catch (e) {
      appLog('Reminder scheduling failed: $e');
    }
  }

  Future<void> _schedule(int id, ReminderCopy c, DateTime at) async {
    await _notif.zonedSchedule(id, c.title, c.body,
      tz.TZDateTime.from(at, tz.local),
      const NotificationDetails(
        android: AndroidNotificationDetails(_channelId, 'Practice reminders',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          icon: '@mipmap/ic_launcher'),
        iOS: DarwinNotificationDetails(
          presentAlert: true, presentBadge: false, presentSound: true)),
      payload: jsonEncode({'route': c.route}),
      // Inexact: no exact-alarm permission needed (Google Play policy).
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle);
  }

  // ── Taps ────────────────────────────────────────────────────

  void _onTapped(NotificationResponse r) => _handlePayload(r.payload);

  void _handlePayload(String? payload) {
    if (payload == null) return;
    try {
      final route = (jsonDecode(payload) as Map)['route'];
      if (route is String && ReminderRoute.all.contains(route)) {
        tappedRoute.value = route;
      }
    } catch (_) {}
  }

  /// Returns and clears a tapped route waiting to be opened.
  String? takeTappedRoute() {
    final r = tappedRoute.value;
    tappedRoute.value = null;
    return r;
  }

  Future<void> cancelAllNotifications() async {
    await _notif.cancelAll();
  }
}
