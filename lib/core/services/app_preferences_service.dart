import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Selectable accent presets for Flow Mode's UI.
enum AppAccentPreset {
  terracotta(
    label: 'Orange',
    swatchColor: Color(0xFFD3432B),
    lightAccent: Color(0xFFD3432B),
    darkAccent: Color(0xFFE55D45),
  ),
  monochrome(
    label: 'Monochrome',
    swatchColor: Color(0xFFE4E4E0),
    lightAccent: Color(0xFFE4E4E0),
    darkAccent: Color(0xFFF2F2F2),
  ),
  cobalt(
    label: 'Cobalt',
    swatchColor: Color(0xFF2563EB),
    lightAccent: Color(0xFF2563EB),
    darkAccent: Color(0xFF60A5FA),
  ),
  emerald(
    label: 'Emerald',
    swatchColor: Color(0xFF059669),
    lightAccent: Color(0xFF059669),
    darkAccent: Color(0xFF34D399),
  ),
  amber(
    label: 'Amber',
    swatchColor: Color(0xFFD97706),
    lightAccent: Color(0xFFD97706),
    darkAccent: Color(0xFFFBBF24),
  );

  const AppAccentPreset({
    required this.label,
    required this.swatchColor,
    required this.lightAccent,
    required this.darkAccent,
  });

  final String label;
  final Color swatchColor;
  final Color lightAccent;
  final Color darkAccent;

  Color accentFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkAccent : lightAccent;

  Color onAccentFor(Brightness brightness) {
    final resolved = accentFor(brightness);
    return ThemeData.estimateBrightnessForColor(resolved) == Brightness.light
        ? const Color(0xFF111111)
        : Colors.white;
  }

  static AppAccentPreset? fromName(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

/// Selectable daily focus goal presets (in minutes) surfaced in Settings.
const List<int> kDailyFocusGoalPresets = <int>[60, 90, 120, 180, 240];

/// SharedPreferences keys for [AppPreferencesNotifier].
const String kAppThemeModePrefKey = 'app_pref_theme_mode';
const String kAppAccentPresetPrefKey = 'app_pref_accent_preset';
const String kAppHapticsEnabledPrefKey = 'app_pref_haptics_enabled';
const String kAppDailyFocusGoalPrefKey = 'app_pref_daily_focus_goal_minutes';

/// Immutable customization preferences exposed by [appPreferencesProvider].
@immutable
class AppPreferencesState {
  const AppPreferencesState({
    this.themeMode = ThemeMode.system,
    this.accentPreset = AppAccentPreset.terracotta,
    this.hapticsEnabled = true,
    this.dailyFocusGoalMinutes = 120,
    this.isLoaded = false,
  });

  final ThemeMode themeMode;
  final AppAccentPreset accentPreset;
  final bool hapticsEnabled;
  final int dailyFocusGoalMinutes;
  final bool isLoaded;

  AppPreferencesState copyWith({
    ThemeMode? themeMode,
    AppAccentPreset? accentPreset,
    bool? hapticsEnabled,
    int? dailyFocusGoalMinutes,
    bool? isLoaded,
  }) {
    return AppPreferencesState(
      themeMode: themeMode ?? this.themeMode,
      accentPreset: accentPreset ?? this.accentPreset,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      dailyFocusGoalMinutes:
          dailyFocusGoalMinutes ?? this.dailyFocusGoalMinutes,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

final appPreferencesProvider =
    NotifierProvider<AppPreferencesNotifier, AppPreferencesState>(
  AppPreferencesNotifier.new,
);

/// Manages theme, accent color, haptics, and default focus target in cached
/// [SharedPreferences].
class AppPreferencesNotifier extends Notifier<AppPreferencesState> {
  Future<SharedPreferences>? _prefsFuture;
  bool _bootstrapped = false;
  bool _dirtyTheme = false;
  bool _dirtyAccent = false;
  bool _dirtyHaptics = false;
  bool _dirtyGoal = false;

  Future<SharedPreferences> _getPrefs() =>
      _prefsFuture ??= SharedPreferences.getInstance();

  @override
  AppPreferencesState build() {
    if (!_bootstrapped) {
      _bootstrapped = true;
      unawaited(Future<void>.microtask(_loadInitial));
    }
    return const AppPreferencesState();
  }

  Future<void> _loadInitial() async {
    try {
      final prefs = await _getPrefs();
      if (!ref.mounted) return;

      final storedTheme = _parseThemeMode(prefs.getString(kAppThemeModePrefKey));
      final storedAccent =
          AppAccentPreset.fromName(prefs.getString(kAppAccentPresetPrefKey));
      final storedHaptics = prefs.getBool(kAppHapticsEnabledPrefKey);
      final storedGoal = prefs.getInt(kAppDailyFocusGoalPrefKey);

      state = state.copyWith(
        themeMode: !_dirtyTheme && storedTheme != null ? storedTheme : null,
        accentPreset:
            !_dirtyAccent && storedAccent != null ? storedAccent : null,
        hapticsEnabled:
            !_dirtyHaptics && storedHaptics != null ? storedHaptics : null,
        dailyFocusGoalMinutes:
            !_dirtyGoal && storedGoal != null && storedGoal > 0
                ? storedGoal
                : null,
        isLoaded: true,
      );
    } catch (e) {
      debugPrint('Failed loading app preferences: $e');
      if (ref.mounted) {
        state = state.copyWith(isLoaded: true);
      }
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _dirtyTheme = true;
    state = state.copyWith(themeMode: mode, isLoaded: true);
    try {
      final prefs = await _getPrefs();
      await prefs.setString(kAppThemeModePrefKey, mode.name);
    } catch (e) {
      debugPrint('Failed saving theme mode preference: $e');
    }
  }

  Future<void> setAccentPreset(AppAccentPreset preset) async {
    _dirtyAccent = true;
    state = state.copyWith(accentPreset: preset, isLoaded: true);
    try {
      final prefs = await _getPrefs();
      await prefs.setString(kAppAccentPresetPrefKey, preset.name);
    } catch (e) {
      debugPrint('Failed saving accent preset preference: $e');
    }
  }

  Future<void> setHapticsEnabled(bool enabled) async {
    _dirtyHaptics = true;
    state = state.copyWith(hapticsEnabled: enabled, isLoaded: true);
    try {
      final prefs = await _getPrefs();
      await prefs.setBool(kAppHapticsEnabledPrefKey, enabled);
    } catch (e) {
      debugPrint('Failed saving haptics preference: $e');
    }
  }

  Future<void> setDailyFocusGoalMinutes(int minutes) async {
    if (minutes <= 0) return;
    _dirtyGoal = true;
    state = state.copyWith(dailyFocusGoalMinutes: minutes, isLoaded: true);
    try {
      final prefs = await _getPrefs();
      await prefs.setInt(kAppDailyFocusGoalPrefKey, minutes);
    } catch (e) {
      debugPrint('Failed saving daily focus goal preference: $e');
    }
  }

  static ThemeMode? _parseThemeMode(String? raw) {
    return switch (raw) {
      'system' => ThemeMode.system,
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => null,
    };
  }
}
