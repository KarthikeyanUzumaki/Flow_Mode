import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';

/// Computes real persisted focus durations from `focus_sessions` & `focus_pauses`.
class FocusStatsRepository {
  FocusStatsRepository({
    required this._db,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _nowProvider;

  /// One-shot calculation of focused seconds intersecting [localDateKey].
  Future<int> getFocusedSecondsForDate(String localDateKey) async {
    final bounds = DateTimeUtils.localDayBoundsUtcMs(localDateKey);
    final sessions = await _db.focusDao.getNonDiscardedFocusSessions();
    final nowUtcMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final relevant = sessions.where((s) {
      final effectiveEnd = s.endedAt ?? nowUtcMs;
      return effectiveEnd > bounds.startUtcMs && s.startedAt < bounds.endUtcMs;
    }).toList();

    if (relevant.isEmpty) return 0;

    final pauses = await _db.focusDao.getPausesForSessionIds(
      relevant.map((s) => s.id).toList(),
    );
    final pausesBySession = <String, List<FocusPauseRow>>{};
    for (final p in pauses) {
      pausesBySession.putIfAbsent(p.sessionId, () => <FocusPauseRow>[]).add(p);
    }

    return computeFocusedSecondsInWindow(
      sessions: relevant,
      pausesBySession: pausesBySession,
      windowStartUtcMs: bounds.startUtcMs,
      windowEndUtcMs: bounds.endUtcMs,
      nowUtcMs: nowUtcMs,
    );
  }

  /// Watches total focused seconds intersecting [localDateKey]'s local calendar day.
  Stream<int> watchFocusedSecondsForDate(String localDateKey) {
    final bounds = DateTimeUtils.localDayBoundsUtcMs(localDateKey);
    return _db.focusDao.watchNonDiscardedFocusSessions().asyncMap((sessions) async {
      final relevant = sessions.where((s) {
        final effectiveEnd = s.endedAt ?? _nowProvider().toUtc().millisecondsSinceEpoch;
        return effectiveEnd > bounds.startUtcMs && s.startedAt < bounds.endUtcMs;
      }).toList();

      if (relevant.isEmpty) return 0;

      final pauses = await _db.focusDao.getPausesForSessionIds(
        relevant.map((s) => s.id).toList(),
      );
      final pausesBySession = <String, List<FocusPauseRow>>{};
      for (final p in pauses) {
        pausesBySession.putIfAbsent(p.sessionId, () => <FocusPauseRow>[]).add(p);
      }

      return computeFocusedSecondsInWindow(
        sessions: relevant,
        pausesBySession: pausesBySession,
        windowStartUtcMs: bounds.startUtcMs,
        windowEndUtcMs: bounds.endUtcMs,
        nowUtcMs: _nowProvider().toUtc().millisecondsSinceEpoch,
      );
    });
  }

  /// Calculates total active (non-paused) focus seconds intersecting
  /// `[windowStartUtcMs, windowEndUtcMs)` across [sessions].
  static int computeFocusedSecondsInWindow({
    required List<FocusSessionRow> sessions,
    required Map<String, List<FocusPauseRow>> pausesBySession,
    required int windowStartUtcMs,
    required int windowEndUtcMs,
    required int nowUtcMs,
  }) {
    var totalMs = 0;

    for (final session in sessions) {
      if (session.phase != 'focus' || session.status == 'discarded') continue;

      final sessionPauses = List<FocusPauseRow>.from(
        pausesBySession[session.id] ?? const <FocusPauseRow>[],
      )..sort((a, b) => a.pausedAt.compareTo(b.pausedAt));

      final openPause = sessionPauses.cast<FocusPauseRow?>().firstWhere(
            (p) => p!.resumedAt == null,
            orElse: () => null,
          );

      final effectiveEnd = session.endedAt ??
          (session.status == 'paused' && openPause != null
              ? openPause.pausedAt
              : nowUtcMs);

      if (effectiveEnd <= session.startedAt) continue;

      // Completed sessions without detailed pause intervals fall back cleanly
      // to stored duration when no pause rows exist and bounds lie inside window.
      var cursor = session.startedAt;
      for (final pause in sessionPauses) {
        final pauseStart = math.max(cursor, math.min(pause.pausedAt, effectiveEnd));
        if (pauseStart > cursor) {
          totalMs += _overlapMs(
            cursor,
            pauseStart,
            windowStartUtcMs,
            windowEndUtcMs,
          );
        }
        final pauseEnd = pause.resumedAt ?? effectiveEnd;
        cursor = math.max(cursor, math.min(pauseEnd, effectiveEnd));
      }

      if (effectiveEnd > cursor) {
        totalMs += _overlapMs(
          cursor,
          effectiveEnd,
          windowStartUtcMs,
          windowEndUtcMs,
        );
      }
    }

    return totalMs ~/ 1000;
  }

  static int _overlapMs(int aStart, int aEnd, int bStart, int bEnd) {
    final start = math.max(aStart, bStart);
    final end = math.min(aEnd, bEnd);
    return end > start ? end - start : 0;
  }
}

final focusStatsRepositoryProvider = Provider<FocusStatsRepository>((ref) {
  return FocusStatsRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
