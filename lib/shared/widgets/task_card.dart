import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';
import '../../core/utils/format_utils.dart';
import '../../features/tasks/domain/task_models.dart';
import 'category_badge.dart';
import 'flow_card.dart';
import 'priority_indicator.dart';

/// Reusable interactive task card displaying title, priority, category,
/// due date/time, completion checkbox, tap-to-view, and swipe quick actions.
class TaskCard extends StatelessWidget {
  const TaskCard({
    super.key,
    required this.item,
    required this.todayKey,
    required this.onToggleComplete,
    required this.onTap,
    required this.onReschedule,
    required this.onDelete,
    this.onToggleInProgress,
    this.onSkipOccurrence,
  });

  final TaskItem item;
  final String todayKey;
  final VoidCallback onToggleComplete;
  final VoidCallback onTap;
  final VoidCallback onReschedule;
  final Future<bool> Function() onDelete;
  final VoidCallback? onToggleInProgress;
  final VoidCallback? onSkipOccurrence;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final isOverdue = item.isOverdueOn(todayKey);
    final dueLabel = FormatUtils.formatTaskDueLabel(
      dueDate: item.dueDate,
      dueTimeMinutes: item.dueTimeMinutes,
      todayKey: todayKey,
    );

    return Dismissible(
      key: ValueKey('task_card_${item.itemKey}'),
      background: _SwipeActionBackground(
        alignment: Alignment.centerLeft,
        color: colors.surfaceSubtle,
        icon: Icons.event_repeat_rounded,
        label: 'Reschedule',
        foreground: colors.textPrimary,
      ),
      secondaryBackground: _SwipeActionBackground(
        alignment: Alignment.centerRight,
        color: colors.danger.withValues(alpha: 0.14),
        icon: Icons.delete_outline_rounded,
        label: 'Delete',
        foreground: colors.danger,
      ),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          onReschedule();
          return false;
        }
        return onDelete();
      },
      child: FlowCard(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.md,
        ),
        onTap: () {
          unawaited(HapticFeedback.lightImpact());
          onToggleComplete();
        },
        onLongPress: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TaskCheckbox(
              isCompleted: item.isCompleted,
              isInProgress: item.isInProgress,
              onTap: () {
                unawaited(HapticFeedback.lightImpact());
                onToggleComplete();
              },
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            fontSize: 15,
                            decoration: item.isCompleted
                                ? TextDecoration.lineThrough
                                : null,
                            color: item.isCompleted
                                ? colors.textSecondary
                                : colors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      if (item.isRecurring)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.repeat_rounded,
                            size: 15,
                            color: colors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                  if (item.description.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      item.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PriorityIndicator(priority: item.priority),
                      if (item.category != null)
                        CategoryBadge(
                          name: item.category!.name,
                          color: Color(item.category!.colour),
                        ),
                      if (item.isInProgress && !item.isCompleted)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accentSoft,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                          child: Text(
                            'In progress',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isOverdue
                                ? Icons.schedule_rounded
                                : Icons.calendar_today_outlined,
                            size: 12,
                            color: isOverdue
                                ? colors.danger
                                : colors.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              isOverdue ? '$dueLabel \u00B7 Overdue' : dueLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: isOverdue
                                    ? colors.danger
                                    : colors.textSecondary,
                                fontWeight: isOverdue
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Edit task',
              onPressed: onTap,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 36,
              ),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.edit_outlined,
                size: 18,
                color: colors.textSecondary,
              ),
            ),
            _QuickActionMenu(
              item: item,
              onEdit: onTap,
              onToggleComplete: onToggleComplete,
              onToggleInProgress: onToggleInProgress,
              onReschedule: onReschedule,
              onSkipOccurrence: onSkipOccurrence,
              onDelete: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskCheckbox extends StatelessWidget {
  const _TaskCheckbox({
    required this.isCompleted,
    required this.isInProgress,
    required this.onTap,
  });

  final bool isCompleted;
  final bool isInProgress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    return Semantics(
      button: true,
      checked: isCompleted,
      label: isCompleted ? 'Mark incomplete' : 'Mark complete',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: AnimatedContainer(
              duration: AppDurations.fast,
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: isCompleted
                    ? colors.accent
                    : (isInProgress ? colors.accentSoft : Colors.transparent),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: isCompleted || isInProgress
                      ? colors.accent
                      : colors.textSecondary.withValues(alpha: 0.6),
                  width: 1.6,
                ),
              ),
              child: isCompleted
                  ? const Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: Colors.white,
                    )
                  : (isInProgress
                      ? Center(
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: colors.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        )
                      : null),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickActionMenu extends StatelessWidget {
  const _QuickActionMenu({
    required this.item,
    required this.onEdit,
    required this.onToggleComplete,
    required this.onReschedule,
    required this.onDelete,
    this.onToggleInProgress,
    this.onSkipOccurrence,
  });

  final TaskItem item;
  final VoidCallback onEdit;
  final VoidCallback onToggleComplete;
  final VoidCallback onReschedule;
  final Future<bool> Function() onDelete;
  final VoidCallback? onToggleInProgress;
  final VoidCallback? onSkipOccurrence;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    return PopupMenuButton<String>(
      tooltip: 'Task actions',
      icon: Icon(
        Icons.more_horiz_rounded,
        color: colors.textSecondary,
        size: 20,
      ),
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
        side: BorderSide(color: colors.divider),
      ),
      onSelected: (value) async {
        switch (value) {
          case 'edit':
            onEdit();
          case 'complete':
            onToggleComplete();
          case 'in_progress':
            onToggleInProgress?.call();
          case 'reschedule':
            onReschedule();
          case 'skip':
            onSkipOccurrence?.call();
          case 'delete':
            await onDelete();
        }
      },
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: 'edit',
          child: Text('View / Edit details'),
        ),
        PopupMenuItem(
          value: 'complete',
          child: Text(item.isCompleted ? 'Reopen task' : 'Complete task'),
        ),
        if (!item.isCompleted && onToggleInProgress != null)
          PopupMenuItem(
            value: 'in_progress',
            child: Text(
              item.isInProgress ? 'Move back to To Do' : 'Mark In Progress',
            ),
          ),
        const PopupMenuItem(
          value: 'reschedule',
          child: Text('Reschedule'),
        ),
        if (item.isRecurring && item.isOpen && onSkipOccurrence != null)
          const PopupMenuItem(
            value: 'skip',
            child: Text('Skip this occurrence'),
          ),
        PopupMenuItem(
          value: 'delete',
          child: Text(
            'Delete',
            style: TextStyle(color: colors.danger),
          ),
        ),
      ],
    );
  }
}

class _SwipeActionBackground extends StatelessWidget {
  const _SwipeActionBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
    required this.foreground,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: foreground, size: 18),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: foreground,
                ),
          ),
        ],
      ),
    );
  }
}
