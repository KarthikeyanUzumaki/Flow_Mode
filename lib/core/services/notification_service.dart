import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../database/app_database.dart';
import '../utils/clock_provider.dart';
import '../utils/date_time_utils.dart';

/// Computes a deterministic positive 31-bit notification ID using FNV-1a.
///
/// Keying on `'task:<id>'` or `'occurrence:<id>'` guarantees edits and
/// reschedules reuse the exact same Android notification ID rather than
/// accumulating duplicate alarms.
int computeDeterministicNotificationId(String key) {
  var hash = 0x811c9dc5;
  for (final codeUnit in key.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final masked = hash & 0x7fffffff;
  return masked == 0 ? 1 : masked;
}

/// Pure DST-aware wall-clock reminder trigger calculator.
abstract final class ReminderScheduleCalculator {
  static const int defaultAllDayDueMinutes = 9 * 60;
  static bool _timeZonesInitialized = false;

  static void ensureTimeZonesInitialized() {
    if (_timeZonesInitialized) return;
    if (tz.timeZoneDatabase.locations.isEmpty) {
      tz_data.initializeTimeZones();
    }
    _timeZonesInitialized = true;
  }

  /// Resolves [locationName] (including IANA link aliases like `Asia/Calcutta`)
  /// if present in the TZ database, otherwise UTC.
  static tz.Location resolveLocation(String? locationName) {
    ensureTimeZonesInitialized();
    if (locationName != null &&
        tz.timeZoneDatabase.locations.containsKey(locationName)) {
      return tz.getLocation(locationName);
    }
    return tz.UTC;
  }

  /// Computes local reminder fire time from a local due calendar date,
  /// due minute (`null` defaults to 9:00 AM), and offset minutes.
  static ({
    int remindAtUtcMs,
    String localDate,
    int remindTimeMinutes,
  }) computeTrigger({
    required String dateKey,
    required int? dueTimeMinutes,
    required int offsetMinutes,
    tz.Location? location,
  }) {
    final dt = DateTimeUtils.parseLocalDateKey(dateKey);
    final baseMinutes = dueTimeMinutes ?? defaultAllDayDueMinutes;
    final baseHour = baseMinutes ~/ 60;
    final baseMinute = baseMinutes % 60;

    if (location != null || tz.timeZoneDatabase.locations.isNotEmpty) {
      final effectiveLocation = location ?? tz.local;
      final baseZoned = tz.TZDateTime(
        effectiveLocation,
        dt.year,
        dt.month,
        dt.day,
        baseHour,
        baseMinute,
      );
      final trigger = baseZoned.subtract(Duration(minutes: offsetMinutes));
      return (
        remindAtUtcMs: trigger.toUtc().millisecondsSinceEpoch,
        localDate: DateTimeUtils.formatDateParts(
          trigger.year,
          trigger.month,
          trigger.day,
        ),
        remindTimeMinutes: trigger.hour * 60 + trigger.minute,
      );
    }

    final baseLocal = DateTime(dt.year, dt.month, dt.day, baseHour, baseMinute);
    final triggerLocal = baseLocal.subtract(Duration(minutes: offsetMinutes));
    return (
      remindAtUtcMs: triggerLocal.toUtc().millisecondsSinceEpoch,
      localDate: DateTimeUtils.formatDateParts(
        triggerLocal.year,
        triggerLocal.month,
        triggerLocal.day,
      ),
      remindTimeMinutes: triggerLocal.hour * 60 + triggerLocal.minute,
    );
  }
}

/// Deep-link payload encoded into each scheduled notification.
@immutable
class NotificationTapTarget {
  const NotificationTapTarget({
    required this.taskId,
    this.occurrenceId,
    this.scheduledDate,
  });

  final String taskId;
  final String? occurrenceId;
  final String? scheduledDate;

  String get itemKey => occurrenceId ?? taskId;

  String encode() => jsonEncode(<String, dynamic>{
        'taskId': taskId,
        if (occurrenceId != null) 'occurrenceId': occurrenceId,
        if (scheduledDate != null) 'scheduledDate': scheduledDate,
      });

  static NotificationTapTarget? tryDecode(String? payload) {
    if (payload == null || payload.trim().isEmpty) return null;
    try {
      final raw = jsonDecode(payload);
      if (raw is! Map<String, dynamic>) return null;
      final taskId = raw['taskId'];
      if (taskId is! String || taskId.isEmpty) return null;
      return NotificationTapTarget(
        taskId: taskId,
        occurrenceId: raw['occurrenceId'] as String?,
        scheduledDate: raw['scheduledDate'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Capability and sync snapshot exposed to Settings and task sheets.
@immutable
class NotificationStatusSnapshot {
  const NotificationStatusSnapshot({
    required this.isSupportedPlatform,
    required this.notificationsEnabled,
    required this.exactAlarmsAllowed,
    required this.usedInexactFallback,
    required this.scheduledCount,
    required this.timezoneName,
    this.lastSyncError,
  });

  const NotificationStatusSnapshot.initial()
      : isSupportedPlatform = false,
        notificationsEnabled = true,
        exactAlarmsAllowed = true,
        usedInexactFallback = false,
        scheduledCount = 0,
        timezoneName = 'UTC',
        lastSyncError = null;

  final bool isSupportedPlatform;
  final bool notificationsEnabled;
  final bool exactAlarmsAllowed;
  final bool usedInexactFallback;
  final int scheduledCount;
  final String timezoneName;
  final String? lastSyncError;

  NotificationStatusSnapshot copyWith({
    bool? isSupportedPlatform,
    bool? notificationsEnabled,
    bool? exactAlarmsAllowed,
    bool? usedInexactFallback,
    int? scheduledCount,
    String? timezoneName,
    String? lastSyncError,
    bool clearSyncError = false,
  }) {
    return NotificationStatusSnapshot(
      isSupportedPlatform: isSupportedPlatform ?? this.isSupportedPlatform,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      exactAlarmsAllowed: exactAlarmsAllowed ?? this.exactAlarmsAllowed,
      usedInexactFallback: usedInexactFallback ?? this.usedInexactFallback,
      scheduledCount: scheduledCount ?? this.scheduledCount,
      timezoneName: timezoneName ?? this.timezoneName,
      lastSyncError:
          clearSyncError ? null : (lastSyncError ?? this.lastSyncError),
    );
  }
}

/// Platform abstraction over native notification & timezone capabilities
/// so notification logic is 100% unit-testable without an emulator.
abstract class NotificationPlatformClient {
  bool get isSupported;

  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
  });

  Future<String?> getLaunchPayload();

  Future<bool> requestNotificationPermission();

  Future<bool> areNotificationsEnabled();

  Future<bool> canScheduleExactNotifications();

  Future<bool> requestExactAlarmsPermission();

  Future<void> openAppNotificationSettings();

  Future<List<int>> getPendingNotificationIds();

  Future<void> scheduleZonedNotification({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required String payload,
    required bool exact,
  });

  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  });

  Future<void> cancelNotification(int id);

  Future<void> cancelAllNotifications();

  Future<String> getDeviceTimezoneName();
}

/// Production Android implementation backed by `flutter_local_notifications`.
class LocalNotificationPlatformClient implements NotificationPlatformClient {
  LocalNotificationPlatformClient({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const MethodChannel _tzChannel =
      MethodChannel('com.flowmode.app/device_timezone');

  static const String reminderChannelId = 'flow_mode_task_reminders';
  static const String reminderChannelName = 'Task Reminders';
  static const String reminderChannelDescription =
      'Scheduled alerts for upcoming tasks and recurring habits.';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  @override
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  AndroidNotificationDetails _androidDetails() {
    return const AndroidNotificationDetails(
      reminderChannelId,
      reminderChannelName,
      channelDescription: reminderChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@drawable/ic_notification',
      category: AndroidNotificationCategory.reminder,
    );
  }

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
  }) async {
    if (!isSupported || _initialized) return;

    const androidInit = AndroidInitializationSettings('@drawable/ic_notification');
    const initSettings = InitializationSettings(android: androidInit);

    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (response) {
        onNotificationTap(response.payload);
      },
    );

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(
      const AndroidNotificationChannel(
        reminderChannelId,
        reminderChannelName,
        description: reminderChannelDescription,
        importance: Importance.high,
      ),
    );
    _initialized = true;
  }

  @override
  Future<String?> getLaunchPayload() async {
    if (!isSupported) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp ?? false) {
        return details?.notificationResponse?.payload;
      }
    } catch (_) {
      // Safe fallback in test or unsupported hosts.
    }
    return null;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (!isSupported) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return (await android?.requestNotificationsPermission()) ?? false;
  }

  @override
  Future<bool> areNotificationsEnabled() async {
    if (!isSupported) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return (await android?.areNotificationsEnabled()) ?? false;
  }

  @override
  Future<bool> canScheduleExactNotifications() async {
    if (!isSupported) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return (await android?.canScheduleExactNotifications()) ?? false;
  }

  @override
  Future<bool> requestExactAlarmsPermission() async {
    if (!isSupported) return false;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return (await android?.requestExactAlarmsPermission()) ?? false;
  }

  @override
  Future<void> openAppNotificationSettings() async {
    if (!isSupported) return;
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.openAppNotificationSettings();
  }

  @override
  Future<List<int>> getPendingNotificationIds() async {
    if (!isSupported) return const <int>[];
    final pending = await _plugin.pendingNotificationRequests();
    return pending.map((e) => e.id).toList();
  }

  @override
  Future<void> scheduleZonedNotification({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required String payload,
    required bool exact,
  }) async {
    if (!isSupported) return;
    final details = NotificationDetails(android: _androidDetails());
    await _plugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      notificationDetails: details,
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }

  @override
  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {
    if (!isSupported) return;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(android: _androidDetails()),
      payload: payload,
    );
  }

  @override
  Future<void> cancelNotification(int id) async {
    if (!isSupported) return;
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> cancelAllNotifications() async {
    if (!isSupported) return;
    await _plugin.cancelAll();
  }

  @override
  Future<String> getDeviceTimezoneName() async {
    if (!isSupported) return 'UTC';
    try {
      final zone = await _tzChannel.invokeMethod<String>('getLocalTimezone');
      if (zone != null && zone.isNotEmpty) {
        return zone;
      }
    } catch (_) {
      // Fallback safely when channel unavailable.
    }
    return 'UTC';
  }
}

/// Safe no-op notification platform used in host widget tests without plugins.
class NoopNotificationPlatformClient implements NotificationPlatformClient {
  @override
  bool get isSupported => false;

  @override
  Future<bool> areNotificationsEnabled() async => true;

  @override
  Future<void> cancelAllNotifications() async {}

  @override
  Future<void> cancelNotification(int id) async {}

  @override
  Future<bool> canScheduleExactNotifications() async => true;

  @override
  Future<String> getDeviceTimezoneName() async => 'UTC';

  @override
  Future<String?> getLaunchPayload() async => null;

  @override
  Future<List<int>> getPendingNotificationIds() async => const <int>[];

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
  }) async {}

  @override
  Future<void> openAppNotificationSettings() async {}

  @override
  Future<bool> requestExactAlarmsPermission() async => true;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<void> scheduleZonedNotification({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required String payload,
    required bool exact,
  }) async {}

  @override
  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {}
}

/// Coordinates Android reminder scheduling, cancellation, exact-alarm fallback,
/// timezone initialization, and notification-tap navigation.
class NotificationService {
  NotificationService({
    required this._client,
    DateTime Function()? nowProvider,
    this.maxScheduledAlarms = 50,
  }) : _nowProvider = nowProvider ?? DateTime.now;

  final NotificationPlatformClient _client;
  final DateTime Function() _nowProvider;
  final int maxScheduledAlarms;

  final StreamController<NotificationTapTarget> _tapController =
      StreamController<NotificationTapTarget>.broadcast();
  final StreamController<NotificationStatusSnapshot> _statusController =
      StreamController<NotificationStatusSnapshot>.broadcast();

  NotificationStatusSnapshot _status = const NotificationStatusSnapshot.initial();
  NotificationTapTarget? _pendingInitialTarget;
  bool _initialized = false;
  Future<void> _syncQueue = Future<void>.value();

  Stream<NotificationTapTarget> get onTapStream => _tapController.stream;
  Stream<NotificationStatusSnapshot> get statusStream =>
      _statusController.stream;
  NotificationStatusSnapshot get currentStatus => _status;

  NotificationTapTarget? consumePendingInitialTarget() {
    final target = _pendingInitialTarget;
    _pendingInitialTarget = null;
    return target;
  }

  void _emitStatus(NotificationStatusSnapshot next) {
    _status = next;
    if (!_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  /// Initializes timezone database, platform notification channel, and tap hook.
  Future<void> initialize({String? timezoneOverride}) async {
    if (_initialized) return;
    ReminderScheduleCalculator.ensureTimeZonesInitialized();

    final tzName = timezoneOverride ?? await _client.getDeviceTimezoneName();
    final location = ReminderScheduleCalculator.resolveLocation(tzName);
    tz.setLocalLocation(location);

    await _client.initialize(onNotificationTap: _handleTapPayload);
    final launchPayload = await _client.getLaunchPayload();
    final launchTarget = NotificationTapTarget.tryDecode(launchPayload);
    if (launchTarget != null) {
      _pendingInitialTarget = launchTarget;
      _tapController.add(launchTarget);
    }

    _initialized = true;
    await refreshCapabilities(timezoneName: location.name);
  }

  /// Refreshes local TZ location when device timezone/locale shifts.
  Future<bool> refreshTimezone({String? timezoneOverride}) async {
    ReminderScheduleCalculator.ensureTimeZonesInitialized();
    final prevName = _status.timezoneName;
    final nextName = timezoneOverride ?? await _client.getDeviceTimezoneName();
    final location = ReminderScheduleCalculator.resolveLocation(nextName);
    tz.setLocalLocation(location);
    await refreshCapabilities(timezoneName: location.name);
    return prevName != location.name;
  }

  void _handleTapPayload(String? payload) {
    final target = NotificationTapTarget.tryDecode(payload);
    if (target != null && !_tapController.isClosed) {
      _tapController.add(target);
    }
  }

  Future<NotificationStatusSnapshot> refreshCapabilities({
    String? timezoneName,
  }) async {
    final supported = _client.isSupported;
    final enabled = supported ? await _client.areNotificationsEnabled() : true;
    final exact =
        supported ? await _client.canScheduleExactNotifications() : true;
    final pendingIds = await _client.getPendingNotificationIds();
    final updated = _status.copyWith(
      isSupportedPlatform: supported,
      notificationsEnabled: enabled,
      exactAlarmsAllowed: exact,
      usedInexactFallback: !exact,
      scheduledCount: pendingIds.length,
      timezoneName: timezoneName ?? tz.local.name,
    );
    _emitStatus(updated);
    return updated;
  }

  /// Requests Android 13+ notification permission without crashing when denied.
  Future<bool> ensureNotificationPermission() async {
    if (!_initialized) {
      await initialize();
    }
    if (!_client.isSupported) return true;
    final already = await _client.areNotificationsEnabled();
    if (already) {
      await refreshCapabilities();
      return true;
    }
    final granted = await _client.requestNotificationPermission();
    await refreshCapabilities();
    return granted;
  }

  /// Optional explicit user trigger for Android 14+ exact alarm setting.
  Future<bool> requestExactAlarmsPermission() async {
    if (!_initialized) {
      await initialize();
    }
    final granted = await _client.requestExactAlarmsPermission();
    await refreshCapabilities();
    return granted;
  }

  Future<void> openSystemNotificationSettings() {
    return _client.openAppNotificationSettings();
  }

  /// Synchronizes the OS pending notification queue with active `reminders`
  /// stored in SQLite, canceling stale notifications and gracefully falling
  /// back to inexact alarms whenever exact alarm permission is absent.
  Future<void> syncScheduledReminders(List<ReminderRow> scheduledRows) {
    _syncQueue = _syncQueue.then((_) => _performSync(scheduledRows));
    return _syncQueue;
  }

  Future<void> _performSync(List<ReminderRow> scheduledRows) async {
    if (!_initialized) {
      await initialize();
    }

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final activeFuture = scheduledRows
        .where((r) => r.status == 'scheduled' && r.remindAtUtc > nowMs)
        .toList()
      ..sort((a, b) => a.remindAtUtc.compareTo(b.remindAtUtc));

    final boundedFuture = activeFuture.take(maxScheduledAlarms).toList();
    final desiredIds = boundedFuture.map((r) => r.notificationId).toSet();

    final existingPendingIds = await _client.getPendingNotificationIds();
    for (final id in existingPendingIds) {
      if (!desiredIds.contains(id)) {
        await _client.cancelNotification(id);
      }
    }

    if (!_client.isSupported) {
      _emitStatus(
        _status.copyWith(
          scheduledCount: boundedFuture.length,
          clearSyncError: true,
        ),
      );
      return;
    }

    final notificationsEnabled = await _client.areNotificationsEnabled();
    var canExact = await _client.canScheduleExactNotifications();
    var usedFallback = !canExact;
    String? syncError;

    for (final row in boundedFuture) {
      final scheduledDate = tz.TZDateTime.fromMillisecondsSinceEpoch(
        tz.local,
        row.remindAtUtc,
      );
      final target = NotificationTapTarget(
        taskId: row.taskId ?? '',
        occurrenceId: row.occurrenceId,
        scheduledDate: row.localDate,
      );
      final body = _formatNotificationBody(row);

      try {
        await _client.scheduleZonedNotification(
          id: row.notificationId,
          title: row.title,
          body: body,
          scheduledDate: scheduledDate,
          payload: target.encode(),
          exact: canExact,
        );
      } on PlatformException catch (e) {
        // If exact alarm permission was revoked mid-sync, fall back gracefully
        // to Doze-aware inexact scheduling rather than failing the task save.
        if (canExact &&
            (e.code.contains('exact_alarms') ||
                (e.message?.contains('exact') ?? false))) {
          canExact = false;
          usedFallback = true;
          try {
            await _client.scheduleZonedNotification(
              id: row.notificationId,
              title: row.title,
              body: body,
              scheduledDate: scheduledDate,
              payload: target.encode(),
              exact: false,
            );
          } catch (fallbackErr) {
            syncError = '$fallbackErr';
          }
        } else {
          syncError = e.message ?? e.code;
        }
      } catch (e) {
        syncError = '$e';
      }
    }

    final actualPending = await _client.getPendingNotificationIds();
    _emitStatus(
      _status.copyWith(
        isSupportedPlatform: _client.isSupported,
        notificationsEnabled: notificationsEnabled,
        exactAlarmsAllowed: canExact,
        usedInexactFallback: usedFallback,
        scheduledCount: actualPending.length,
        timezoneName: tz.local.name,
        lastSyncError: syncError,
        clearSyncError: syncError == null,
      ),
    );
  }

  String _formatNotificationBody(ReminderRow row) {
    final hour = row.remindTimeMinutes ~/ 60;
    final minute = row.remindTimeMinutes % 60;
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
    final paddedMin = minute.toString().padLeft(2, '0');
    return 'Task reminder \u00B7 $displayHour:$paddedMin $period';
  }

  Future<void> cancelReminderId(int id) async {
    await _client.cancelNotification(id);
    await refreshCapabilities();
  }

  Future<void> dispose() async {
    await _tapController.close();
    await _statusController.close();
  }
}

final notificationPlatformClientProvider =
    Provider<NotificationPlatformClient>((ref) {
  if (!kIsWeb && Platform.isAndroid) {
    return LocalNotificationPlatformClient();
  }
  return NoopNotificationPlatformClient();
});

final notificationServiceProvider = Provider<NotificationService>((ref) {
  final service = NotificationService(
    client: ref.watch(notificationPlatformClientProvider),
    nowProvider: ref.watch(nowProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
