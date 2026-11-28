import 'package:flow_mode/app/theme/app_colors.dart';
import 'package:flow_mode/app/theme/app_theme.dart';
import 'package:flow_mode/core/services/app_preferences_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Flow Mode design tokens', () {
    test('light theme matches specification hex palette', () {
      const light = AppColors.light;
      expect(light.accent, const Color(0xFFD3432B));
      expect(light.background, const Color(0xFFF5F5F3));
      expect(light.surface, const Color(0xFFFFFFFF));
      expect(light.textPrimary, const Color(0xFF202020));
      expect(light.textSecondary, const Color(0xFF888888));
      expect(light.divider, const Color(0xFFEEEEEE));
      expect(AppTheme.light().scaffoldBackgroundColor, light.background);
    });

    test('dark theme matches specification hex palette', () {
      const dark = AppColors.dark;
      expect(dark.accent, const Color(0xFFD3432B));
      expect(dark.background, const Color(0xFF151515));
      expect(dark.surface, const Color(0xFF202020));
      expect(dark.textPrimary, const Color(0xFFF5F5F5));
      expect(dark.textSecondary, const Color(0xFFA0A0A0));
      expect(AppTheme.dark().scaffoldBackgroundColor, dark.background);
    });

    test('AppTheme parameterizes colorScheme.primary and dynamic onPrimary across all AppAccentPresets', () {
      for (final preset in AppAccentPreset.values) {
        final lightTheme = AppTheme.light(preset);
        final darkTheme = AppTheme.dark(preset);
        expect(lightTheme.colorScheme.primary, preset.lightAccent);
        expect(darkTheme.colorScheme.primary, preset.darkAccent);
        expect(lightTheme.colorScheme.onPrimary, preset.onAccentFor(Brightness.light));
        expect(darkTheme.colorScheme.onPrimary, preset.onAccentFor(Brightness.dark));
        expect(lightTheme.scaffoldBackgroundColor, AppColors.light.background);
        expect(darkTheme.scaffoldBackgroundColor, AppColors.dark.background);
      }

      // Monochrome in Light Mode uses a light fill paired with dark onPrimary ink (no white-on-white).
      final monoLight = AppTheme.light(AppAccentPreset.monochrome);
      expect(
        ThemeData.estimateBrightnessForColor(monoLight.colorScheme.onPrimary),
        Brightness.dark,
      );
      expect(monoLight.colorScheme.onPrimary, const Color(0xFF111111));
    });

    test('contribution heatmap green palette is distinct from terracotta accent', () {
      for (final palette in [AppColors.light, AppColors.dark]) {
        expect(palette.heatmapLevels, hasLength(5));
        expect(palette.heatmapLevels.toSet(), hasLength(5));
        expect(palette.heatmapLevels, isNot(contains(palette.accent)));
      }
    });

    test('AppColors.lerp interpolates cleanly', () {
      final mid = AppColors.light.lerp(AppColors.dark, 0.5);
      expect(mid.heatmapLevels, hasLength(5));
      expect(mid.accent, AppColors.terracotta);
    });
  });
}
