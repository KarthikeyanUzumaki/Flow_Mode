import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../shared/widgets/flow_card.dart';
import '../../domain/calendar_models.dart';

/// Full monthly calendar widget inspired by reference image 2 with Flow Mode
/// terracotta accents and clear open vs completed status dots.
class MonthlyCalendarGrid extends StatelessWidget {
  const MonthlyCalendarGrid({
    super.key,
    required this.displayedMonth,
    required this.selectedDateKey,
    required this.todayKey,
    required this.weekStart,
    required this.cells,
    required this.onSelectDate,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onPickMonthYear,
    required this.onGoToToday,
  });

  final CalendarMonthYear displayedMonth;
  final String selectedDateKey;
  final String todayKey;
  final WeekStartDay weekStart;
  final List<CalendarDaySummary> cells;
  final ValueChanged<String> onSelectDate;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onPickMonthYear;
  final VoidCallback onGoToToday;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final isCompact = MediaQuery.sizeOf(context).width < 360;
    final monthLabel = DateFormat('MMMM yyyy').format(
      DateTime(displayedMonth.year, displayedMonth.month, 1),
    );
    final showTodayShortcut = !cells.any((c) => c.isToday && c.isCurrentMonth) ||
        selectedDateKey != todayKey;

    final orderedWeekdays = weekStart.orderedIsoWeekdays;
    final rowCount = (cells.length / 7).ceil();

    return FlowCard(
      padding: EdgeInsets.all(isCompact ? AppSpacing.md : AppSpacing.lg),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                visualDensity: VisualDensity.compact,
                onPressed: onPreviousMonth,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: InkWell(
                  onTap: onPickMonthYear,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xs,
                      horizontal: AppSpacing.xs,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            monthLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: colors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (showTodayShortcut)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.xxs),
                  child: ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: const Text('Today'),
                    onPressed: onGoToToday,
                  ),
                ),
              IconButton(
                tooltip: 'Next month',
                visualDensity: VisualDensity.compact,
                onPressed: onNextMonth,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (final isoDay in orderedWeekdays)
                Expanded(
                  child: Center(
                    child: Text(
                      weekStart.shortWeekdayLabel(isoDay),
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          for (var r = 0; r < rowCount; r++) ...[
            Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: _MonthDayCellTile(
                      cell: cells[r * 7 + c],
                      isSelected: cells[r * 7 + c].dateKey == selectedDateKey,
                      isCompact: isCompact,
                      onTap: () => onSelectDate(cells[r * 7 + c].dateKey),
                    ),
                  ),
              ],
            ),
            if (r < rowCount - 1) const SizedBox(height: 2),
          ],
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _LegendDot(color: colors.accent, label: 'Open'),
              const SizedBox(width: AppSpacing.lg),
              _LegendDot(color: colors.success, label: 'Completed'),
            ],
          ),
        ],
      ),
    );
  }
}

class _MonthDayCellTile extends StatelessWidget {
  const _MonthDayCellTile({
    required this.cell,
    required this.isSelected,
    required this.isCompact,
    required this.onTap,
  });

  final CalendarDaySummary cell;
  final bool isSelected;
  final bool isCompact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final circleSize = isCompact ? 30.0 : 34.0;

    final Color textColor;
    if (isSelected) {
      textColor = Colors.white;
    } else if (!cell.isCurrentMonth) {
      textColor = colors.textSecondary.withValues(alpha: 0.42);
    } else if (cell.isToday) {
      textColor = colors.accent;
    } else {
      textColor = colors.textPrimary;
    }

    return Semantics(
      button: true,
      selected: isSelected,
      label:
          '${cell.dateKey}, ${cell.openCount} open, ${cell.completedCount} completed',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: circleSize,
                height: circleSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? colors.accent
                      : (cell.isToday ? colors.accentSoft : Colors.transparent),
                  border: cell.isToday && !isSelected
                      ? Border.all(color: colors.accent, width: 1.4)
                      : null,
                ),
                child: Text(
                  '${cell.dayNumber}',
                  style: textTheme.labelLarge?.copyWith(
                    fontSize: isCompact ? 12 : 13,
                    fontWeight: (isSelected || cell.isToday)
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (cell.openCount > 0)
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: cell.overdueCount > 0
                              ? colors.danger
                              : colors.accent,
                        ),
                      ),
                    if (cell.completedCount > 0)
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 1.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.success,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.color,
    required this.label,
  });

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}
