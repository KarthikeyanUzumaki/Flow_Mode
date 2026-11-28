import 'package:flutter/material.dart';

import '../../core/services/app_preferences_service.dart';

/// Design tokens and semantic theme color extension for Flow Mode.
///
/// Terracotta is reserved for primary task/action accents, while the
/// GitHub-inspired green ramp is isolated strictly for contribution analytics.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.accent,
    required this.accentSoft,
    required this.background,
    required this.surface,
    required this.surfaceSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.divider,
    required this.priorityHigh,
    required this.priorityMedium,
    required this.priorityLow,
    required this.success,
    required this.warning,
    required this.danger,
    required this.heatmapLevels,
  });

  final Color accent;
  final Color accentSoft;
  final Color background;
  final Color surface;
  final Color surfaceSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color divider;
  final Color priorityHigh;
  final Color priorityMedium;
  final Color priorityLow;
  final Color success;
  final Color warning;
  final Color danger;

  /// Five discrete intensity colors (Level 0 .. Level 4) for the heatmap.
  final List<Color> heatmapLevels;

  static const Color terracotta = Color(0xFFD3432B);

  static const AppColors light = AppColors(
    accent: terracotta,
    accentSoft: Color(0x1AD3432B),
    background: Color(0xFFF5F5F3),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFF0F0ED),
    textPrimary: Color(0xFF202020),
    textSecondary: Color(0xFF888888),
    divider: Color(0xFFEEEEEE),
    priorityHigh: terracotta,
    priorityMedium: Color(0xFFC98A2E),
    priorityLow: Color(0xFF7B8794),
    success: Color(0xFF2E8B57),
    warning: Color(0xFFC98A2E),
    danger: Color(0xFFC93B2B),
    heatmapLevels: <Color>[
      Color(0xFFEBEDF0),
      Color(0xFF9BE9A8),
      Color(0xFF40C463),
      Color(0xFF30A14E),
      Color(0xFF216E39),
    ],
  );

  static const AppColors dark = AppColors(
    accent: terracotta,
    accentSoft: Color(0x29D3432B),
    background: Color(0xFF151515),
    surface: Color(0xFF202020),
    surfaceSubtle: Color(0xFF292929),
    textPrimary: Color(0xFFF5F5F5),
    textSecondary: Color(0xFFA0A0A0),
    divider: Color(0xFF2D2D2D),
    priorityHigh: Color(0xFFE55D45),
    priorityMedium: Color(0xFFD99B3B),
    priorityLow: Color(0xFF8A94A3),
    success: Color(0xFF39D353),
    warning: Color(0xFFD99B3B),
    danger: Color(0xFFE55D45),
    heatmapLevels: <Color>[
      Color(0xFF1E2328),
      Color(0xFF0E4429),
      Color(0xFF006D32),
      Color(0xFF26A641),
      Color(0xFF39D353),
    ],
  );

  /// Builds an [AppColors] palette with clean monochrome surfaces and the
  /// user-selected [accent] highlight color.
  static AppColors forTheme({
    required Brightness brightness,
    required AppAccentPreset accent,
  }) {
    final isDark = brightness == Brightness.dark;
    final base = isDark ? dark : light;
    final resolvedAccent = accent.accentFor(brightness);
    return base.copyWith(
      accent: resolvedAccent,
      accentSoft: resolvedAccent.withValues(alpha: isDark ? 0.16 : 0.10),
    );
  }

  @override
  AppColors copyWith({
    Color? accent,
    Color? accentSoft,
    Color? background,
    Color? surface,
    Color? surfaceSubtle,
    Color? textPrimary,
    Color? textSecondary,
    Color? divider,
    Color? priorityHigh,
    Color? priorityMedium,
    Color? priorityLow,
    Color? success,
    Color? warning,
    Color? danger,
    List<Color>? heatmapLevels,
  }) {
    return AppColors(
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      divider: divider ?? this.divider,
      priorityHigh: priorityHigh ?? this.priorityHigh,
      priorityMedium: priorityMedium ?? this.priorityMedium,
      priorityLow: priorityLow ?? this.priorityLow,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      heatmapLevels: heatmapLevels ?? this.heatmapLevels,
    );
  }

  @override
  AppColors lerp(covariant ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      priorityHigh: Color.lerp(priorityHigh, other.priorityHigh, t)!,
      priorityMedium: Color.lerp(priorityMedium, other.priorityMedium, t)!,
      priorityLow: Color.lerp(priorityLow, other.priorityLow, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      heatmapLevels: List<Color>.generate(
        heatmapLevels.length,
        (i) => Color.lerp(heatmapLevels[i], other.heatmapLevels[i], t)!,
      ),
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get flowColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}
