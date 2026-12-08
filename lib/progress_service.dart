import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Totals for one finished interview, as saved to `users/{uid}/sessions`.
class SessionSummary {
  const SessionSummary({
    required this.avgConfidence,
    required this.totalFillers,
    required this.totalWords,
    required this.avgWordsPerSecond,
    required this.questions,
  });
  final double avgConfidence;
  final int totalFillers;
  final int totalWords;
  final double avgWordsPerSecond;
  final List<Map<String, dynamic>> questions;
}

class ProgressService {
  static FirebaseFirestore get _db  => FirebaseFirestore.instance;
  static String?           get _uid => FirebaseAuth.instance.currentUser?.uid;

  static double _num(Object? v) => v is num && v.isFinite ? v.toDouble() : 0.0;
  static int _fillers(Object? v) => v is List ? v.length : 0;

  /// Session totals from per-answer results. Pure and null-safe: a missing
  /// or malformed field counts as zero instead of throwing (which used to
  /// lose the whole session), and an empty interview gives zeros, not NaN.
  static SessionSummary summarise(List<Map<String, dynamic>> results) {
    // Answers that couldn't be scored are left out of the average.
    final confs = results
      .where((r) => r['scored'] != false)
      .map((r) => _num(r['confidence'])).toList();
    final avgConf = confs.isEmpty ? 0.0
      : confs.reduce((a, b) => a + b) / confs.length;
    final fillers = results.fold<int>(0, (s, r) => s + _fillers(r['fillerWords']));
    final words = results.fold<int>(0, (s, r) => s + _num(r['wordCount']).round());
    final wps = results.isEmpty ? 0.0
      : results.fold<double>(0.0, (s, r) => s + _num(r['wordsPerSecond'])) / results.length;
    return SessionSummary(
      avgConfidence: avgConf,
      totalFillers: fillers,
      totalWords: words,
      avgWordsPerSecond: wps,
      questions: results.map((r) => <String, dynamic>{
        'q':           r['question'],
        'confidence':  r['scored'] == false ? null : r['confidence'],
        'scored':      r['scored'] != false,
        'fillers':     _fillers(r['fillerWords']),
        'words':       r['wordCount'],
        'sentiment':   r['sentiment'],
      }).toList(),
    );
  }

  static Future<void> saveSession({
    required String company,
    required String jobTitle,
    required List<Map<String, dynamic>> results,
    required Map<String, dynamic>? aiFeedback,
  }) async {
    final uid = _uid;
    if (uid == null) return;
    final s = summarise(results);

    await _db.collection('users').doc(uid)
      .collection('sessions').add({
        'timestamp':         FieldValue.serverTimestamp(),
        'company':           company,
        'jobTitle':          jobTitle,
        'overallConfidence': s.avgConfidence,
        'totalFillers':      s.totalFillers,
        'totalWords':        s.totalWords,
        'avgWordsPerSecond': s.avgWordsPerSecond,
        'questionCount':     results.length,
        'topStrength':       aiFeedback?['topStrength']    ?? '',
        'topImprovement':    aiFeedback?['topImprovement'] ?? '',
        'questions':         s.questions,
      });
  }

  static Future<List<Map<String, dynamic>>> getSessions({int limit = 30}) async {
    final uid = _uid;
    if (uid == null) return [];
    try {
      final snap = await _db.collection('users').doc(uid)
        .collection('sessions')
        .orderBy('timestamp', descending: true)
        .limit(limit)
        .get();
      return snap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
    } catch (_) { return []; }
  }

  /// How many interviews were saved before now, and the best overall
  /// score among them. Read-only. Ignores a session this phone is still
  /// saving, so it can be called while the new one is being written.
  /// Null if it can't be loaded (signed out, offline).
  static Future<({int count, double? best})?> getHistorySummary() async {
    final uid = _uid;
    if (uid == null) return null;
    try {
      final col = _db.collection('users').doc(uid).collection('sessions');
      final results = await Future.wait([
        col.count().get(),
        col.orderBy('overallConfidence', descending: true).limit(3).get(),
      ]);
      final count = (results[0] as AggregateQuerySnapshot).count ?? 0;
      final top = (results[1] as QuerySnapshot<Map<String, dynamic>>).docs
          .where((d) => !d.metadata.hasPendingWrites)
          .map((d) => d.data()['overallConfidence'])
          .whereType<num>()
          .where((v) => v.isFinite);
      return (count: count, best: top.isEmpty ? null : top.first.toDouble());
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> getStats() async =>
      statsFrom(await getSessions(limit: 30));

  /// Progress stats from sessions ordered newest first (as [getSessions]
  /// returns them). Pure and null-safe.
  static Map<String, dynamic> statsFrom(List<Map<String, dynamic>> sessions) {
    if (sessions.isEmpty) {
      return {'total': 0, 'avgConf': 0.0, 'best': 0.0, 'trend': <double>[]};
    }
    final confs  = sessions.map((s) => _num(s['overallConfidence'])).toList();
    final avg    = confs.reduce((a, b) => a + b) / confs.length;
    final best   = confs.reduce((a, b) => a > b ? a : b);
    // The newest ten, oldest of those first, so the chart ends on the
    // latest session. (Reversing before taking used to keep the ten
    // OLDEST sessions once there were more than ten.)
    final trend  = confs.take(10).toList().reversed.toList();
    final fillers= sessions.map((s) => _num(s['totalFillers']).round()).toList();
    final avgF   = fillers.reduce((a, b) => a + b) / fillers.length;
    return {
      'total':   sessions.length,
      'avgConf': avg,
      'best':    best,
      'trend':   trend,
      'avgFillers': avgF,
      'sessions': sessions.take(5).toList(),
    };
  }
}
