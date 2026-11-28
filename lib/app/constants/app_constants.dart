import 'package:flutter/material.dart';

/// Core application-wide constants and domain enums.
abstract final class AppConstants {
  static const String appName = 'Flow Mode';
  static const String appVersion = '1.0.0';
  static const String appTagline = 'PLAN \u2192 FOCUS \u2192 COMPLETE \u2192 TRACK \u2192 IMPROVE';

  // Native Android platform channel identifiers (wired in Phase 5).
  static const String focusMethodChannel = 'com.flowmode.app/focus_bridge';
  static const String focusEventChannel = 'com.flowmode.app/focus_events';
}

enum TaskPriority {
  high('High'),
  medium('Medium'),
  low('Low');

  const TaskPriority(this.label);
  final String label;
}

enum FocusModeType {
  stopwatch('Stopwatch'),
  pomodoro25('Pomodoro 25/5'),
  pomodoro50('Pomodoro 50/10'),
  pomodoroCustom('Custom Pomodoro');

  const FocusModeType(this.label);
  final String label;
}

enum ContributionMode {
  tasks('Tasks'),
  focus('Focus'),
  combined('Combined');

  const ContributionMode(this.label);
  final String label;
}

enum AppThemeOption {
  system('System', ThemeMode.system),
  light('Light', ThemeMode.light),
  dark('Dark', ThemeMode.dark);

  const AppThemeOption(this.label, this.themeMode);
  final String label;
  final ThemeMode themeMode;
}
