/// Plans practice reminders. Pure Dart (no plugins), so the rules are
/// unit-tested:
///  - at most 3 in any 7 days, and never 2 on the same day (2+ days apart);
///  - only at 12:15 or 17:45 device time, never 20:00-08:00;
///  - nothing for the first 2 days after the app was last opened;
///  - after 3 in a row without the app being opened, a 14-day pause, one
///    gentle last reminder, then silence until the app is opened again.
/// Plans are rebuilt every time the app is opened, so anyone using the
/// app regularly gets few or none.
library;

enum ReminderKind {
  practiceRole,
  quickPractice,
  cvGlowUp,
  interviewWeek,
  toughQuestions,
  gentleReturn,
}

/// Where a tap on the reminder leads.
class ReminderRoute {
  ReminderRoute._();
  static const practiceRole = 'practice_role';
  static const practice = 'practice';
  static const cvBuilder = 'cv_builder';
  static const all = [practiceRole, practice, cvBuilder];
}

class ReminderCopy {
  const ReminderCopy(this.title, this.body, this.route);
  final String title;
  final String body;
  final String route;
}

class PlannedReminder {
  const PlannedReminder(this.at, this.kind);
  final DateTime at;
  final ReminderKind kind;
  @override
  String toString() => 'PlannedReminder($at, $kind)';
}

class ReminderPlanner {
  ReminderPlanner._();

  static const int maxPerWeek = 3;
  static const int minGapDays = 2;
  static const int firstAfterDays = 2;
  static const int pauseDays = 14;
  static const int quietFromHour = 20; // 20:00
  static const int quietToHour = 8;    // 08:00

  /// Lunch and early-evening slots, alternating by day.
  static const List<(int, int)> slots = [(12, 15), (17, 45)];

  static bool inQuietHours(DateTime t) =>
      t.hour >= quietFromHour || t.hour < quietToHour;

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  static int _daysBetween(DateTime a, DateTime b) =>
      _day(b).difference(_day(a)).inHours ~/ 24;

  /// Plans the next reminders after the app was opened at [now].
  /// [recentlySent]: reminders that already went out (any age; only the
  /// last 7 days matter). [hasRole]: a job title is known for copy.
  /// [rotation]: varies which messages come first.
  static List<PlannedReminder> plan({
    required DateTime now,
    List<DateTime> recentlySent = const [],
    bool hasRole = false,
    int rotation = 0,
  }) {
    final kinds = hasRole
        ? const [ReminderKind.practiceRole, ReminderKind.cvGlowUp, ReminderKind.interviewWeek]
        : const [ReminderKind.quickPractice, ReminderKind.cvGlowUp, ReminderKind.toughQuestions];
    final events = recentlySent.where((t) => t.isBefore(now)).toList()..sort();
    final out = <PlannedReminder>[];

    bool fits(DateTime at) {
      final all = [...events, ...out.map((p) => p.at)];
      for (final e in all) {
        if (_daysBetween(e, at).abs() < minGapDays) return false;
      }
      // Every 7-day window that would contain [at] keeps to the cap.
      for (var start = at.subtract(const Duration(days: 6));
          !start.isAfter(at);
          start = start.add(const Duration(days: 1))) {
        final from = _day(start);
        final to = from.add(const Duration(days: 7));
        final n = all.where((e) => !e.isBefore(from) && e.isBefore(to)).length;
        if (n + 1 > maxPerWeek) return false;
      }
      return true;
    }

    var d = firstAfterDays;
    while (out.length < maxPerWeek && d < 60) {
      final (h, m) = slots[d % slots.length];
      final at = DateTime(now.year, now.month, now.day + d, h, m);
      if (!inQuietHours(at) && fits(at)) {
        out.add(PlannedReminder(at, kinds[(rotation + out.length) % kinds.length]));
      }
      d++;
    }
    if (out.length == maxPerWeek) {
      final last = out.last.at;
      final (h, m) = slots[0];
      out.add(PlannedReminder(
          DateTime(last.year, last.month, last.day + pauseDays, h, m),
          ReminderKind.gentleReturn));
    }
    return out;
  }

  /// Short, encouraging copy. Never includes scores or CV content (it
  /// shows on the lock screen). [role] is the last practised job title.
  static ReminderCopy copy(ReminderKind kind, {String? role}) {
    final r = cleanRole(role);
    switch (kind) {
      case ReminderKind.practiceRole:
        if (r != null) {
          return ReminderCopy('Ready for round 2? 🎯',
              'Practise your $r interview in 5 minutes.', ReminderRoute.practiceRole);
        }
        return copy(ReminderKind.quickPractice);
      case ReminderKind.quickPractice:
        return const ReminderCopy('Got 5 minutes? 🎯',
            'Run a quick practice interview and keep your answers sharp.', ReminderRoute.practice);
      case ReminderKind.cvGlowUp:
        return const ReminderCopy('Give your CV a glow-up ✨',
            'Get it past the screening bots today.', ReminderRoute.cvBuilder);
      case ReminderKind.interviewWeek:
        return const ReminderCopy('Interview this week?',
            'Run one quick practice before the big day.', ReminderRoute.practice);
      case ReminderKind.toughQuestions:
        return const ReminderCopy('Can you handle the tough ones? 💪',
            'Practise the questions recruiters love to ask.', ReminderRoute.practice);
      case ReminderKind.gentleReturn:
        return const ReminderCopy('Whenever you\'re ready',
            'A 5-minute practice interview is here for you.', ReminderRoute.practice);
    }
  }

  /// A short, single-line job title, or null.
  static String? cleanRole(String? role) {
    final r = (role ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (r.isEmpty || r.length > 40) return null;
    return r;
  }
}
