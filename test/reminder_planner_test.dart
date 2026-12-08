import 'package:flutter_test/flutter_test.dart';
import 'package:interviewai/reminder_planner.dart';

void main() {
  int maxIn7Days(List<DateTime> ts) {
    final s = [...ts]..sort();
    var best = 0;
    for (final a in s) {
      final day = DateTime(a.year, a.month, a.day);
      for (var off = 0; off < 7; off++) {
        final from = day.subtract(Duration(days: off));
        final to = from.add(const Duration(days: 7));
        final n = s.where((t) => !t.isBefore(from) && t.isBefore(to)).length;
        if (n > best) best = n;
      }
    }
    return best;
  }

  final now = DateTime(2026, 12, 8, 9, 30);

  test('3 reminders in the first week, then a gentle one after a 14-day pause', () {
    final p = ReminderPlanner.plan(now: now);
    expect(p.length, 4);
    final first3 = p.take(3).map((e) => e.at).toList();
    expect(first3.last.difference(now).inDays, lessThan(8));
    expect(maxIn7Days(first3), lessThanOrEqualTo(3));
    expect(p[3].kind, ReminderKind.gentleReturn);
    expect(p[3].at.difference(p[2].at).inDays, greaterThanOrEqualTo(14));
  });

  test('never in quiet hours, never two on one day, nothing in the first 2 days', () {
    for (var h = 0; h < 24; h++) {
      final n = DateTime(2026, 12, 8, h, 5);
      final p = ReminderPlanner.plan(now: n);
      for (final r in p) {
        expect(ReminderPlanner.inQuietHours(r.at), isFalse, reason: '${r.at}');
        expect(r.at.hour == 12 || r.at.hour == 17, isTrue);
        expect(r.at.difference(DateTime(n.year, n.month, n.day)).inDays, greaterThanOrEqualTo(2));
      }
      final days = p.map((r) => DateTime(r.at.year, r.at.month, r.at.day)).toSet();
      expect(days.length, p.length);
    }
  });

  test('counts reminders already sent: still max 3 in any 7 days', () {
    // Opened the app every day for 3 weeks, re-planning each time, with
    // whatever had already fired counting as sent.
    final sent = <DateTime>[];
    var t = now;
    for (var day = 0; day < 21; day++) {
      final p = ReminderPlanner.plan(now: t, recentlySent: sent);
      sent.addAll(p.map((e) => e.at).where((a) => a.isBefore(t.add(const Duration(days: 1)))));
      t = t.add(const Duration(days: 1));
    }
    expect(sent, isEmpty, reason: 'daily users get no reminders at all');

    // Opens every 3 days: reminders fire in between.
    sent.clear();
    t = now;
    for (var i = 0; i < 10; i++) {
      final p = ReminderPlanner.plan(now: t, recentlySent: sent);
      final next = t.add(const Duration(days: 3));
      sent.addAll(p.map((e) => e.at).where((a) => a.isBefore(next)));
      t = next;
    }
    expect(sent, isNotEmpty);
    expect(maxIn7Days(sent), lessThanOrEqualTo(3));
    final s = [...sent]..sort();
    for (var i = 1; i < s.length; i++) {
      expect(s[i].difference(s[i - 1]).inHours, greaterThanOrEqualTo(24), reason: 'max 1 a day');
    }
  });

  test('copy: role when known, never scores, every kind has a route', () {
    final c = ReminderPlanner.copy(ReminderKind.practiceRole, role: 'Junior Data Analyst');
    expect(c.title, 'Ready for round 2? 🎯');
    expect(c.body, 'Practise your Junior Data Analyst interview in 5 minutes.');
    expect(c.route, ReminderRoute.practiceRole);
    expect(ReminderPlanner.copy(ReminderKind.practiceRole).route, ReminderRoute.practice,
        reason: 'no role -> generic copy');
    for (final k in ReminderKind.values) {
      final x = ReminderPlanner.copy(k, role: 'Teacher');
      expect(ReminderRoute.all, contains(x.route));
      expect('${x.title} ${x.body}', isNot(matches(RegExp(r'\d+ ?%|R\d+|score', caseSensitive: false))));
    }
    expect(ReminderPlanner.copy(ReminderKind.cvGlowUp).route, ReminderRoute.cvBuilder);
  });

  test('cleanRole', () {
    expect(ReminderPlanner.cleanRole('  Data   Analyst \n'), 'Data Analyst');
    expect(ReminderPlanner.cleanRole(''), isNull);
    expect(ReminderPlanner.cleanRole('x' * 41), isNull);
  });

  test('with a role, the first batch offers the same role again', () {
    final p = ReminderPlanner.plan(now: now, hasRole: true);
    expect(p.first.kind, ReminderKind.practiceRole);
  });
}
