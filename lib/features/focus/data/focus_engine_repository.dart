import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/focus_bridge_service.dart';
import '../../../core/utils/date_time_utils.dart';
import '../domain/focus_models.dart';

/// Transactional Drift focus engine & idempotent native journal reconciler.
class FocusEngineRepository {
  FocusEngineRepository({
    required this._db,
    required this._bridge,
    DateTime Function()? nowProvider,
    Uuid? uuid,
  })  : _nowProvider = nowProvider ?? DateTime.now,
        _uuid = uuid ?? const Uuid();

  static const String prefDefaultMode = 'focus_default_mode';
  static const String prefCustomFocusMin = 'focus_custom_minutes';
  static const String prefCustomBreakMin = 'focus_custom_break_minutes';

  final AppDatabase _db;
  final FocusBridgeClient _bridge;
  final DateTime Function() _nowProvider;
  final Uuid _uuid;

  Future<PomodoroSettings> getPomodoroSettings() async {
    final modeStr = await _db.activityDao.getPreference(prefDefaultMode);
    final customFocusStr = await _db.activityDao.getPreference(prefCustomFocusMin);
    final customBreakStr = await _db.activityDao.getPreference(prefCustomBreakMin);

    return PomodoroSettings(
      defaultMode: FocusModeTypeDbExtension.fromDb(modeStr ?? 'pomodoro_25_5'),
      customFocusMinutes: (int.tryParse(customFocusStr ?? '') ?? 25).clamp(1, 180),
      customBreakMinutes: (int.tryParse(customBreakStr ?? '') ?? 5).clamp(1, 60),
    );
  }

  Future<void> savePomodoroSettings(PomodoroSettings settings) async {
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    await _db.transaction(() async {
      await _db.activityDao.setPreference(
        key: prefDefaultMode,
        value: settings.defaultMode.dbValue,
        updatedAtMs: nowMs,
      );
      await _db.activityDao.setPreference(
        key: prefCustomFocusMin,
        value: '${settings.customFocusMinutes.clamp(1, 180)}',
        updatedAtMs: nowMs,
      );
      await _db.activityDao.setPreference(
        key: prefCustomBreakMin,
        value: '${settings.customBreakMinutes.clamp(1, 60)}',
        updatedAtMs: nowMs,
      );
    });
  }

  Stream<List<FocusSessionRow>> watchRecentCompletedSessions({int limit = 15}) {
    return _db.focusDao.watchRecentCompletedSessions(limit: limit);
  }

  Future<FocusSessionRow?> getActiveSession() {
    return _db.focusDao.getActiveSession();
  }

  Future<List<FocusPauseRow>> getPausesForSession(String sessionId) {
    return _db.focusDao.getPausesForSession(sessionId);
  }

  /// Reconciles native Android widget/notification/reboot outbox events into
  /// SQLite idempotently, and ensures any interrupted pre-reboot DB running
  /// row is safely paused at its last checkpoint.
  Future<NativeFocusSnapshot> syncAndRecoverOnStartup() async {
    final snapshot = await _bridge.getState();
    await reconcileJournalEvents(snapshot.pendingJournalEvents);

    // Fallback guard in case a running DB session survived a reboot without
    // a native journal entry (e.g., process killed or storage migrated).
    final dbActive = await _db.focusDao.getActiveSession();
    if (dbActive != null && dbActive.status == 'running') {
      final nativeMatchesRunning = snapshot.activeSession != null &&
          snapshot.activeSession!.sessionId == dbActive.id &&
          snapshot.activeSession!.status == FocusSessionStatus.running;
      final bootChanged = snapshot.bootCount >= 0 &&
          dbActive.bootCount != null &&
          snapshot.bootCount != dbActive.bootCount;

      if (bootChanged && !nativeMatchesRunning) {
        final pauseAtMs = dbActive.updatedAt;
        final existingElapsed = await _computeDbElapsedSeconds(dbActive, pauseAtMs);
        await _db.transaction(() async {
          await _db.focusDao.updateSession(
            dbActive.id,
            FocusSessionsCompanion(
              status: const Value('paused'),
              focusedDurationSeconds: Value(existingElapsed),
              bootCount: Value(snapshot.bootCount),
              updatedAt: Value(pauseAtMs),
            ),
          );
          await _db.focusDao.insertPause(
            FocusPausesCompanion.insert(
              id: _uuid.v4(),
              sessionId: dbActive.id,
              pausedAt: pauseAtMs,
              reason: const Value('device_reboot'),
            ),
          );
        });
      }
    }

    return _bridge.getState();
  }

  Future<int> reconcileJournalEvents(List<NativeJournalEvent> events) async {
    if (events.isEmpty) return 0;

    final sorted = List<NativeJournalEvent>.from(events)
      ..sort((a, b) => a.seq.compareTo(b.seq));
    var highestSeq = -1;
    var appliedCount = 0;

    await _db.transaction(() async {
      final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
      for (final event in sorted) {
        if (event.seq > highestSeq) highestSeq = event.seq;
        if (await _db.focusDao.isWidgetEventReconciled(event.eventId)) {
          continue;
        }
        await _applySingleJournalEventTx(event);
        await _db.focusDao.insertReconciledWidgetEvent(
          ReconciledWidgetEventsCompanion.insert(
            eventId: event.eventId,
            seq: event.seq,
            processedAt: nowMs,
          ),
        );
        appliedCount++;
      }
    });

    if (highestSeq >= 0) {
      await _bridge.acknowledgeJournalEvents(highestSeq);
    }
    return appliedCount;
  }

  Future<void> _applySingleJournalEventTx(NativeJournalEvent event) async {
    switch (event.type) {
      case 'start':
        await _closeAnyOtherActiveSessionTx(event.sessionId, event.wallUtcMs);
        final validTaskId = await _resolveExistingTaskIdTx(event.taskId);
        final localDate = event.localDateStarted.isNotEmpty
            ? event.localDateStarted
            : DateTimeUtils.toLocalDateKey(
                DateTime.fromMillisecondsSinceEpoch(event.wallUtcMs, isUtc: true)
                    .toLocal(),
              );
        await _db.focusDao.upsertSession(
          FocusSessionsCompanion.insert(
            id: event.sessionId,
            taskId: Value(validTaskId),
            taskTitleSnapshot: Value(event.taskTitleSnapshot),
            categoryIdSnapshot: Value(event.categoryIdSnapshot),
            sessionMode: event.mode.dbValue,
            phase: Value(event.phase.dbValue),
            targetDurationSeconds: Value(event.targetDurationSeconds),
            startedAt: event.wallUtcMs,
            focusedDurationSeconds: Value(event.focusedDurationSeconds),
            status: 'running',
            localDateStarted: localDate,
            bootCount: Value(event.bootCount >= 0 ? event.bootCount : null),
            lastReconciledEventId: Value(event.eventId),
            updatedAt: event.wallUtcMs,
          ),
        );

      case 'pause':
      case 'reboot_pause':
        await _ensureSessionExistsForTransitionTx(event, status: 'paused');
        await _db.focusDao.closeOpenPauses(event.sessionId, event.wallUtcMs);
        await _db.focusDao.insertPause(
          FocusPausesCompanion.insert(
            id: _uuid.v4(),
            sessionId: event.sessionId,
            pausedAt: event.wallUtcMs,
            reason: Value(
              event.reason == 'device_reboot' ? 'device_reboot' : 'user',
            ),
          ),
        );
        await _db.focusDao.updateSession(
          event.sessionId,
          FocusSessionsCompanion(
            status: const Value('paused'),
            focusedDurationSeconds: Value(math.max(0, event.focusedDurationSeconds)),
            bootCount: Value(event.bootCount >= 0 ? event.bootCount : null),
            lastReconciledEventId: Value(event.eventId),
            updatedAt: Value(event.wallUtcMs),
          ),
        );

      case 'resume':
        await _ensureSessionExistsForTransitionTx(event, status: 'running');
        await _db.focusDao.closeOpenPauses(event.sessionId, event.wallUtcMs);
        await _db.focusDao.updateSession(
          event.sessionId,
          FocusSessionsCompanion(
            status: const Value('running'),
            focusedDurationSeconds: Value(math.max(0, event.focusedDurationSeconds)),
            bootCount: Value(event.bootCount >= 0 ? event.bootCount : null),
            lastReconciledEventId: Value(event.eventId),
            updatedAt: Value(event.wallUtcMs),
          ),
        );

      case 'finish':
        await _ensureSessionExistsForTransitionTx(event, status: 'completed');
        await _db.focusDao.closeOpenPauses(event.sessionId, event.wallUtcMs);
        final focusedSec = math.max(0, event.focusedDurationSeconds);
        await _db.focusDao.updateSession(
          event.sessionId,
          FocusSessionsCompanion(
            status: const Value('completed'),
            endedAt: Value(event.wallUtcMs),
            focusedDurationSeconds: Value(focusedSec),
            bootCount: Value(event.bootCount >= 0 ? event.bootCount : null),
            lastReconciledEventId: Value(event.eventId),
            updatedAt: Value(event.wallUtcMs),
          ),
        );
        final existing = await _db.focusDao.getSessionById(event.sessionId);
        if (event.phase == FocusPhase.focus && focusedSec > 0) {
          await _insertFocusActivityRecordTx(
            sessionId: event.sessionId,
            endedAtMs: event.wallUtcMs,
            focusedDurationSeconds: focusedSec,
            mode: event.mode,
            taskTitle: existing?.taskTitleSnapshot ?? event.taskTitleSnapshot,
            categoryId:
                existing?.categoryIdSnapshot ?? event.categoryIdSnapshot,
          );
        }

      case 'discard':
        await _ensureSessionExistsForTransitionTx(event, status: 'discarded');
        await _db.focusDao.closeOpenPauses(event.sessionId, event.wallUtcMs);
        await _db.focusDao.updateSession(
          event.sessionId,
          FocusSessionsCompanion(
            status: const Value('discarded'),
            endedAt: Value(event.wallUtcMs),
            lastReconciledEventId: Value(event.eventId),
            updatedAt: Value(event.wallUtcMs),
          ),
        );
    }
  }

  Future<void> _ensureSessionExistsForTransitionTx(
    NativeJournalEvent event, {
    required String status,
  }) async {
    final existing = await _db.focusDao.getSessionById(event.sessionId);
    if (existing != null) return;
    await _closeAnyOtherActiveSessionTx(event.sessionId, event.wallUtcMs);
    final validTaskId = await _resolveExistingTaskIdTx(event.taskId);
    final localDate = event.localDateStarted.isNotEmpty
        ? event.localDateStarted
        : DateTimeUtils.toLocalDateKey(
            DateTime.fromMillisecondsSinceEpoch(event.wallUtcMs, isUtc: true)
                .toLocal(),
          );
    await _db.focusDao.insertSession(
      FocusSessionsCompanion.insert(
        id: event.sessionId,
        taskId: Value(validTaskId),
        taskTitleSnapshot: Value(event.taskTitleSnapshot),
        categoryIdSnapshot: Value(event.categoryIdSnapshot),
        sessionMode: event.mode.dbValue,
        phase: Value(event.phase.dbValue),
        targetDurationSeconds: Value(event.targetDurationSeconds),
        startedAt: math.max(
          0,
          event.wallUtcMs - event.focusedDurationSeconds * 1000,
        ),
        focusedDurationSeconds: Value(math.max(0, event.focusedDurationSeconds)),
        status: status,
        localDateStarted: localDate,
        bootCount: Value(event.bootCount >= 0 ? event.bootCount : null),
        lastReconciledEventId: Value(event.eventId),
        updatedAt: event.wallUtcMs,
      ),
    );
  }

  Future<void> _closeAnyOtherActiveSessionTx(
    String keepSessionId,
    int nowMs,
  ) async {
    final current = await _db.focusDao.getActiveSession();
    if (current == null || current.id == keepSessionId) return;
    await _db.focusDao.closeOpenPauses(current.id, nowMs);
    await _db.focusDao.updateSession(
      current.id,
      FocusSessionsCompanion(
        status: const Value('discarded'),
        endedAt: Value(nowMs),
        updatedAt: Value(nowMs),
      ),
    );
  }

  Future<String?> _resolveExistingTaskIdTx(String? taskId) async {
    if (taskId == null || taskId.isEmpty) return null;
    final exists = await _db.focusDao.taskExists(taskId);
    return exists ? taskId : null;
  }

  Future<FocusSessionRow> startSession({
    String? taskId,
    String? taskTitle,
    String? categoryId,
    required FocusModeType mode,
    required FocusPhase phase,
    int? targetDurationSeconds,
  }) async {
    final sessionId = _uuid.v4();
    final nowLocal = _nowProvider();
    final nowMs = nowLocal.toUtc().millisecondsSinceEpoch;
    final localDate = DateTimeUtils.toLocalDateKey(nowLocal);

    final nativeSnapshot = await _bridge.startSession(
      sessionId: sessionId,
      taskId: taskId,
      taskTitle: taskTitle,
      categoryId: categoryId,
      mode: mode,
      phase: phase,
      targetDurationSeconds: targetDurationSeconds,
    );

    final bootCount = nativeSnapshot?.bootCount;

    late final FocusSessionRow created;
    await _db.transaction(() async {
      await _closeAnyOtherActiveSessionTx(sessionId, nowMs);
      final validTaskId = await _resolveExistingTaskIdTx(taskId);
      await _db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: sessionId,
          taskId: Value(validTaskId),
          taskTitleSnapshot: Value(taskTitle),
          categoryIdSnapshot: Value(categoryId),
          sessionMode: mode.dbValue,
          phase: Value(phase.dbValue),
          targetDurationSeconds: Value(targetDurationSeconds),
          startedAt: nowMs,
          focusedDurationSeconds: const Value(0),
          status: 'running',
          localDateStarted: localDate,
          bootCount: Value(bootCount != null && bootCount >= 0 ? bootCount : null),
          updatedAt: nowMs,
        ),
      );
      created = (await _db.focusDao.getSessionById(sessionId))!;
    });

    return created;
  }

  Future<void> pauseSession({
    required String sessionId,
    int? focusedSecondsOverride,
  }) async {
    final native = await _bridge.pauseSession();
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      final session = await _db.focusDao.getSessionById(sessionId);
      if (session == null || session.status == 'paused') return;
      final computed = (_bridge.isSupported ? native?.computedFocusedSeconds : null) ??
          focusedSecondsOverride ??
          await _computeDbElapsedSeconds(session, nowMs);

      await _db.focusDao.closeOpenPauses(sessionId, nowMs);
      await _db.focusDao.insertPause(
        FocusPausesCompanion.insert(
          id: _uuid.v4(),
          sessionId: sessionId,
          pausedAt: nowMs,
          reason: const Value('user'),
        ),
      );
      await _db.focusDao.updateSession(
        sessionId,
        FocusSessionsCompanion(
          status: const Value('paused'),
          focusedDurationSeconds: Value(computed),
          bootCount: Value(
            native != null && native.bootCount >= 0
                ? native.bootCount
                : session.bootCount,
          ),
          updatedAt: Value(nowMs),
        ),
      );
    });
  }

  Future<void> resumeSession({required String sessionId}) async {
    final native = await _bridge.resumeSession();
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      final session = await _db.focusDao.getSessionById(sessionId);
      if (session == null) return;
      await _db.focusDao.closeOpenPauses(sessionId, nowMs);
      await _db.focusDao.updateSession(
        sessionId,
        FocusSessionsCompanion(
          status: const Value('running'),
          bootCount: Value(
            native != null && native.bootCount >= 0
                ? native.bootCount
                : session.bootCount,
          ),
          updatedAt: Value(nowMs),
        ),
      );
    });
  }

  Future<FocusSessionRow?> finishSession({
    required String sessionId,
    int? focusedSecondsOverride,
  }) async {
    final preState = await _bridge.getState();
    final nativeActive = preState.activeSession;
    final nativeSeconds = (_bridge.isSupported &&
            nativeActive != null &&
            nativeActive.sessionId == sessionId)
        ? nativeActive.computedFocusedSeconds
        : null;

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final session = await _db.focusDao.getSessionById(sessionId);
    if (session == null) {
      await _bridge.finishSession(focusedDurationSeconds: focusedSecondsOverride);
      return null;
    }

    final rawSeconds = focusedSecondsOverride ??
        nativeSeconds ??
        await _computeDbElapsedSeconds(session, nowMs);
    final clampedSeconds = session.targetDurationSeconds != null
        ? rawSeconds.clamp(0, session.targetDurationSeconds!)
        : math.max(0, rawSeconds);

    await _bridge.finishSession(focusedDurationSeconds: clampedSeconds);

    FocusSessionRow? completed;
    await _db.transaction(() async {
      await _db.focusDao.closeOpenPauses(sessionId, nowMs);
      await _db.focusDao.updateSession(
        sessionId,
        FocusSessionsCompanion(
          status: const Value('completed'),
          endedAt: Value(nowMs),
          focusedDurationSeconds: Value(clampedSeconds),
          updatedAt: Value(nowMs),
        ),
      );
      completed = await _db.focusDao.getSessionById(sessionId);
      if (completed != null &&
          completed!.phase == 'focus' &&
          clampedSeconds > 0) {
        await _insertFocusActivityRecordTx(
          sessionId: completed!.id,
          endedAtMs: nowMs,
          focusedDurationSeconds: clampedSeconds,
          mode: FocusModeTypeDbExtension.fromDb(completed!.sessionMode),
          taskTitle: completed!.taskTitleSnapshot,
          categoryId: completed!.categoryIdSnapshot,
        );
      }
    });
    return completed;
  }

  Future<void> discardSession({required String sessionId}) async {
    await _bridge.discardSession();
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    await _db.transaction(() async {
      await _db.focusDao.closeOpenPauses(sessionId, nowMs);
      await _db.focusDao.updateSession(
        sessionId,
        FocusSessionsCompanion(
          status: const Value('discarded'),
          endedAt: Value(nowMs),
          updatedAt: Value(nowMs),
        ),
      );
    });
  }

  Future<void> syncIdleWidgetConfig({
    String? selectedTaskId,
    String? selectedTaskTitle,
    String? selectedCategoryId,
    required int todayCompletedFocusSeconds,
    required PomodoroSettings settings,
  }) {
    final now = _nowProvider();
    final todayKey = DateTimeUtils.toLocalDateKey(now);
    return _bridge.syncWidgetConfig(
      selectedTaskId: selectedTaskId,
      selectedTaskTitle: selectedTaskTitle,
      selectedCategoryId: selectedCategoryId,
      todayCompletedFocusSeconds: todayCompletedFocusSeconds,
      todayDateKey: todayKey,
      defaultMode: settings.defaultMode,
      defaultTargetSeconds:
          settings.targetDurationSeconds(settings.defaultMode, FocusPhase.focus),
    );
  }

  Future<void> _insertFocusActivityRecordTx({
    required String sessionId,
    required int endedAtMs,
    required int focusedDurationSeconds,
    required FocusModeType mode,
    String? taskTitle,
    String? categoryId,
  }) async {
    final local =
        DateTime.fromMillisecondsSinceEpoch(endedAtMs, isUtc: true).toLocal();
    await _db.focusDao.insertActivityIgnoreConflict(
      ActivityRecordsCompanion.insert(
        id: _uuid.v4(),
        activityType: 'focus_completed',
        relatedRecordId: sessionId,
        occurredAt: endedAtMs,
        localDate: DateTimeUtils.toLocalDateKey(local),
        utcOffsetMinutes: local.timeZoneOffset.inMinutes,
        durationSeconds: Value(focusedDurationSeconds),
        metadata: Value(
          jsonEncode(<String, dynamic>{
            'title': ?taskTitle,
            'categoryId': ?categoryId,
            'mode': mode.dbValue,
          }),
        ),
      ),
    );
  }

  Future<int> _computeDbElapsedSeconds(
    FocusSessionRow session,
    int nowUtcMs,
  ) async {
    final pauses = await _db.focusDao.getPausesForSession(session.id);
    var pausedMs = 0;
    var effectiveEnd = nowUtcMs;
    for (final p in pauses) {
      if (p.resumedAt == null) {
        effectiveEnd = math.min(effectiveEnd, p.pausedAt);
      } else {
        pausedMs += math.max(0, p.resumedAt! - p.pausedAt);
      }
    }
    final activeMs = math.max(0, effectiveEnd - session.startedAt - pausedMs);
    return math.max(session.focusedDurationSeconds, activeMs ~/ 1000);
  }
}
