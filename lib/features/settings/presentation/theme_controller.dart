import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../data/backup_repository.dart';

/// Manages the active application [ThemeMode] and persists changes to SQLite.
class ThemeController extends Notifier<ThemeMode> {
  ThemeMode? _pendingWriteTarget;

  @override
  ThemeMode build() {
    final db = ref.watch(appDatabaseProvider);
    final sub = db.activityDao
        .watchPreference(BackupRepository.themeModePrefKey)
        .listen((raw) {
      final parsed = _fromStorage(raw);
      if (parsed == null) return;
      if (_pendingWriteTarget != null) {
        if (parsed == _pendingWriteTarget) {
          _pendingWriteTarget = null;
        }
        return;
      }
      if (state != parsed) {
        state = parsed;
      }
    });
    ref.onDispose(sub.cancel);
    return ThemeMode.system;
  }

  void setThemeMode(ThemeMode mode) {
    _pendingWriteTarget = mode;
    state = mode;
    final db = ref.read(appDatabaseProvider);
    final nowMs = ref.read(nowProvider)().toUtc().millisecondsSinceEpoch;
    unawaited(
      db.activityDao.setPreference(
        key: BackupRepository.themeModePrefKey,
        value: mode.name,
        updatedAtMs: nowMs,
      ),
    );
  }

  static ThemeMode? _fromStorage(String? value) {
    return switch (value) {
      'system' => ThemeMode.system,
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => null,
    };
  }
}

final themeControllerProvider =
    NotifierProvider<ThemeController, ThemeMode>(ThemeController.new);
