import 'package:flutter/material.dart';

import '../../app/constants/app_constants.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';

/// Subtle indicator dot (and optional compact label) for task priority.
class PriorityIndicator extends StatelessWidget {
  const PriorityIndicator({
    super.key,
    required this.priority,
    this.showLabel = false,
  });

  final TaskPriority priority;
  final bool showLabel;

  Color _colorFor(AppColors colors) {
    return switch (priority) {
      TaskPriority.high => colors.priorityHigh,
      TaskPriority.medium => colors.priorityMedium,
      TaskPriority.low => colors.priorityLow,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final dotColor = _colorFor(colors);
    final textTheme = Theme.of(context).textTheme;

    if (!showLabel) {
      return Semantics(
        label: '${priority.label} priority',
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: dotColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            priority.label,
            style: textTheme.labelSmall?.copyWith(
              color: dotColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
