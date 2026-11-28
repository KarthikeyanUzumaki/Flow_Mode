import 'package:flutter/material.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';

/// Shared visual tokens uniting the floating bottom tab bar and floating
/// notification panel into matching pill surfaces.
abstract final class FloatingSurfaceStyle {
  static const double borderRadiusValue = 28;
  static const BorderRadius borderRadius = BorderRadius.all(
    Radius.circular(borderRadiusValue),
  );

  static const double horizontalMargin = AppSpacing.lg; // 16px inset
  static const double bottomMargin = AppSpacing.xs; // 4px
  static const double panelGapAboveTabBar = 10;
  static const double tabBarHeight = 70; // 68px NavigationBar + 2px border

  static BoxDecoration pillDecoration(
    BuildContext context, {
    bool elevatedDialog = false,
  }) {
    final colors = context.flowColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BoxDecoration(
      color: colors.surface,
      borderRadius: borderRadius,
      border: Border.all(color: colors.divider, width: 1),
      boxShadow: isDark
          ? null
          : <BoxShadow>[
              BoxShadow(
                color: elevatedDialog
                    ? const Color(0x12000000)
                    : const Color(0x0B000000),
                blurRadius: elevatedDialog ? 12 : 10,
                offset: const Offset(0, 3),
              ),
            ],
    );
  }
}
