import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/constants/app_constants.dart';
import '../../features/focus/domain/focus_models.dart';

@immutable
sealed class FocusBridgeEvent {
  const FocusBridgeEvent();
}

class FocusNavigateEvent extends FocusBridgeEvent {
  const FocusNavigateEvent(this.route);
  final String route;
}

class FocusJournalBridgeEvent extends FocusBridgeEvent {
  const FocusJournalBridgeEvent(this.event);
  final NativeJournalEvent event;
}

/// Platform interface bridging Dart Focus state and native Android Foreground
/// Service / AppWidget storage cleanly and testably.
abstract class FocusBridgeClient {
  bool get isSupported;

  Stream<FocusBridgeEvent> get events;

  Future<String?> consumeInitialRoute();

  Future<NativeFocusSnapshot> getState();

  Future<NativeActiveSessionSnapshot?> startSession({
    required String sessionId,
    String? taskId,
    String? taskTitle,
    String? categoryId,
    required FocusModeType mode,
    required FocusPhase phase,
    int? targetDurationSeconds,
  });

  Future<NativeActiveSessionSnapshot?> pauseSession();

  Future<NativeActiveSessionSnapshot?> resumeSession();

  Future<void> finishSession({int? focusedDurationSeconds});

  Future<void> discardSession();

  Future<void> syncWidgetConfig({
    String? selectedTaskId,
    String? selectedTaskTitle,
    String? selectedCategoryId,
    required int todayCompletedFocusSeconds,
    required String todayDateKey,
    required FocusModeType defaultMode,
    int? defaultTargetSeconds,
  });

  Future<void> acknowledgeJournalEvents(int maxSeq);
}

class MethodChannelFocusBridgeClient implements FocusBridgeClient {
  MethodChannelFocusBridgeClient()
      : _methodChannel = const MethodChannel(AppConstants.focusMethodChannel),
        _eventChannel = const EventChannel(AppConstants.focusEventChannel);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  Stream<FocusBridgeEvent>? _broadcastStream;

  @override
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  @override
  Stream<FocusBridgeEvent> get events {
    if (!isSupported) return const Stream<FocusBridgeEvent>.empty();
    return _broadcastStream ??= _eventChannel
        .receiveBroadcastStream()
        .map(_decodeStreamEvent)
        .where((e) => e != null)
        .cast<FocusBridgeEvent>()
        .handleError((_) {});
  }

  FocusBridgeEvent? _decodeStreamEvent(dynamic raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final eventType = map['eventType'] as String?;
      if (eventType == 'navigate') {
        final route = map['route'] as String?;
        if (route != null && route.isNotEmpty) {
          return FocusNavigateEvent(route);
        }
      } else if (eventType == 'journal') {
        final eventMap = map['event'] as Map<String, dynamic>?;
        if (eventMap != null) {
          return FocusJournalBridgeEvent(NativeJournalEvent.fromJson(eventMap));
        }
      }
    } catch (_) {
      // Ignore malformed platform payloads safely.
    }
    return null;
  }

  @override
  Future<String?> consumeInitialRoute() async {
    if (!isSupported) return null;
    try {
      return await _methodChannel.invokeMethod<String>('consumeInitialRoute');
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<NativeFocusSnapshot> getState() async {
    if (!isSupported) return const NativeFocusSnapshot.empty();
    try {
      final raw = await _methodChannel.invokeMethod<String>('getState');
      return NativeFocusSnapshot.tryDecode(raw);
    } on MissingPluginException {
      return const NativeFocusSnapshot.empty();
    }
  }

  @override
  Future<NativeActiveSessionSnapshot?> startSession({
    required String sessionId,
    String? taskId,
    String? taskTitle,
    String? categoryId,
    required FocusModeType mode,
    required FocusPhase phase,
    int? targetDurationSeconds,
  }) async {
    if (!isSupported) return null;
    try {
      final raw = await _methodChannel.invokeMethod<String>('startSession', {
        'sessionId': sessionId,
        'taskId': taskId,
        'taskTitle': taskTitle,
        'categoryId': categoryId,
        'sessionMode': mode.dbValue,
        'phase': phase.dbValue,
        'targetDurationSeconds': targetDurationSeconds,
      });
      if (raw == null || raw.isEmpty) return null;
      return NativeActiveSessionSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<NativeActiveSessionSnapshot?> pauseSession() async {
    if (!isSupported) return null;
    try {
      final raw = await _methodChannel.invokeMethod<String>('pauseSession');
      if (raw == null || raw.isEmpty) return null;
      return NativeActiveSessionSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<NativeActiveSessionSnapshot?> resumeSession() async {
    if (!isSupported) return null;
    try {
      final raw = await _methodChannel.invokeMethod<String>('resumeSession');
      if (raw == null || raw.isEmpty) return null;
      return NativeActiveSessionSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> finishSession({int? focusedDurationSeconds}) async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<bool>('finishSession', {
        'focusedDurationSeconds': focusedDurationSeconds,
      });
    } on MissingPluginException {
      // Safe no-op in tests.
    }
  }

  @override
  Future<void> discardSession() async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<bool>('discardSession');
    } on MissingPluginException {
      // Safe no-op in tests.
    }
  }

  @override
  Future<void> syncWidgetConfig({
    String? selectedTaskId,
    String? selectedTaskTitle,
    String? selectedCategoryId,
    required int todayCompletedFocusSeconds,
    required String todayDateKey,
    required FocusModeType defaultMode,
    int? defaultTargetSeconds,
  }) async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<bool>('syncWidgetConfig', {
        'selectedTaskId': selectedTaskId,
        'selectedTaskTitle': selectedTaskTitle,
        'selectedCategoryId': selectedCategoryId,
        'todayCompletedFocusSeconds': todayCompletedFocusSeconds,
        'todayDateKey': todayDateKey,
        'defaultTimerMode': defaultMode.dbValue,
        'defaultTargetSeconds': defaultTargetSeconds,
      });
    } on MissingPluginException {
      // Safe no-op in tests.
    }
  }

  @override
  Future<void> acknowledgeJournalEvents(int maxSeq) async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<bool>('acknowledgeJournalEvents', {
        'maxSeq': maxSeq,
      });
    } on MissingPluginException {
      // Safe no-op in tests.
    }
  }
}

/// Host-test safe no-op bridge client.
class NoopFocusBridgeClient implements FocusBridgeClient {
  @override
  bool get isSupported => false;

  @override
  Stream<FocusBridgeEvent> get events => const Stream<FocusBridgeEvent>.empty();

  @override
  Future<String?> consumeInitialRoute() async => null;

  @override
  Future<NativeFocusSnapshot> getState() async =>
      const NativeFocusSnapshot.empty();

  @override
  Future<NativeActiveSessionSnapshot?> startSession({
    required String sessionId,
    String? taskId,
    String? taskTitle,
    String? categoryId,
    required FocusModeType mode,
    required FocusPhase phase,
    int? targetDurationSeconds,
  }) async =>
      null;

  @override
  Future<NativeActiveSessionSnapshot?> pauseSession() async => null;

  @override
  Future<NativeActiveSessionSnapshot?> resumeSession() async => null;

  @override
  Future<void> finishSession({int? focusedDurationSeconds}) async {}

  @override
  Future<void> discardSession() async {}

  @override
  Future<void> syncWidgetConfig({
    String? selectedTaskId,
    String? selectedTaskTitle,
    String? selectedCategoryId,
    required int todayCompletedFocusSeconds,
    required String todayDateKey,
    required FocusModeType defaultMode,
    int? defaultTargetSeconds,
  }) async {}

  @override
  Future<void> acknowledgeJournalEvents(int maxSeq) async {}
}

final focusBridgeClientProvider = Provider<FocusBridgeClient>((ref) {
  if (!kIsWeb && Platform.isAndroid) {
    return MethodChannelFocusBridgeClient();
  }
  return NoopFocusBridgeClient();
});
