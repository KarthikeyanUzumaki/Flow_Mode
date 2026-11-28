import 'package:flutter/material.dart';

import '../../../../app/constants/app_constants.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/format_utils.dart';
import '../../../../shared/widgets/flow_card.dart';
import '../../../calendar/domain/calendar_models.dart';
import '../../domain/progress_models.dart';

/// GitHub-style calendar contribution heatmap with Tasks, Focus, and Combined modes.
class ContributionHeatmapCard extends StatefulWidget {
  const ContributionHeatmapCard({
    super.key,
    required this.heatmap,
    required this.selectedDateKey,
    required this.onSelectMode,
    required this.onTapDate,
  });

  final HeatmapGridData heatmap;
  final String? selectedDateKey;
  final ValueChanged<ContributionMode> onSelectMode;
  final ValueChanged<HeatmapDayCell> onTapDate;

  @override
  State<ContributionHeatmapCard> createState() =>
      _ContributionHeatmapCardState();
}

class _ContributionHeatmapCardState extends State<ContributionHeatmapCard> {
  static const double _cellSize = 13.0;
  static const double _cellGap = 3.0;
  static const double _colWidth = _cellSize + _cellGap;
  static const List<String> _monthShort = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLatestOrToday());
  }

  @override
  void didUpdateWidget(covariant ContributionHeatmapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.heatmap.year != widget.heatmap.year) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLatestOrToday());
    }
  }

  void _scrollToLatestOrToday() {
    if (!mounted || !_scrollController.hasClients) return;
    final weeks = widget.heatmap.weeks;
    if (weeks.isEmpty) return;

    int? targetCol;
    for (int col = 0; col < weeks.length; col++) {
      for (final cell in weeks[col]) {
        if (cell != null && cell.isToday) {
          targetCol = col;
          break;
        }
      }
      if (targetCol != null) break;
    }

    if (targetCol != null) {
      final viewport = _scrollController.position.viewportDimension;
      final offset = ((targetCol + 1) * _colWidth - viewport * 0.72)
          .clamp(0.0, _scrollController.position.maxScrollExtent);
      _scrollController.jumpTo(offset);
    } else {
      _scrollController.jumpTo(0.0);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<String> _weekdayLabels(WeekStartDay start) {
    if (start == WeekStartDay.sunday) {
      return const <String>['Sun', '', 'Tue', '', 'Thu', '', 'Sat'];
    }
    return const <String>['Mon', '', 'Wed', '', 'Fri', ''];
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final heatmap = widget.heatmap;
    final weeks = heatmap.weeks;
    final rowLabels = _weekdayLabels(heatmap.weekStart);

    // Build month labels spaced per column.
    final monthCols = <int, String>{};
    heatmap.monthColumnIndices.forEach((month, col) {
      if (month >= 1 && month <= 12) {
        monthCols[col] = _monthShort[month - 1];
      }
    });

    return FlowCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final mode in ContributionMode.values)
                ChoiceChip(
                  label: Text(mode.label),
                  selected: heatmap.mode == mode,
                  onSelected: (_) => widget.onSelectMode(mode),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              Text(
                '${heatmap.activeDaysCount} active ${heatmap.activeDaysCount == 1 ? 'day' : 'days'} in ${heatmap.year}',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                'Streak: ${heatmap.currentStreakDays}d · Best: ${heatmap.longestStreakDays}d',
                style: textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Fixed left weekday rail.
              Padding(
                padding: const EdgeInsets.only(top: 18, right: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (int row = 0; row < 7; row++)
                      SizedBox(
                        height: _colWidth,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            row < rowLabels.length ? rowLabels[row] : '',
                            style: textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // Horizontally scrollable grid of weeks.
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Month header row
                      SizedBox(
                        height: 18,
                        width: weeks.length * _colWidth,
                        child: Stack(
                          children: [
                            for (final entry in monthCols.entries)
                              Positioned(
                                left: entry.key * _colWidth,
                                top: 0,
                                child: Text(
                                  entry.value,
                                  style: textTheme.labelSmall?.copyWith(
                                    fontSize: 10,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (int c = 0; c < weeks.length; c++)
                            Column(
                              children: [
                                for (int r = 0; r < 7; r++)
                                  _buildCell(
                                    context,
                                    colors,
                                    weeks[c][r],
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Tap any day to inspect tasks & focus sessions',
                  style: textTheme.labelSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text('Less', style: textTheme.labelSmall),
              const SizedBox(width: 4),
              for (int i = 0; i < colors.heatmapLevels.length; i++)
                Container(
                  width: 11,
                  height: 11,
                  margin: const EdgeInsets.symmetric(horizontal: 1.5),
                  decoration: BoxDecoration(
                    color: colors.heatmapLevels[i],
                    borderRadius: BorderRadius.circular(2.5),
                    border: i == 0
                        ? Border.all(color: colors.divider, width: 0.7)
                        : null,
                  ),
                ),
              const SizedBox(width: 4),
              Text('More', style: textTheme.labelSmall),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCell(
    BuildContext context,
    AppColors colors,
    HeatmapDayCell? cell,
  ) {
    if (cell == null) {
      return const SizedBox(width: _colWidth, height: _colWidth);
    }

    final level = cell.intensityLevel.clamp(0, colors.heatmapLevels.length - 1);
    final fill = colors.heatmapLevels[level];
    final isSelected = widget.selectedDateKey == cell.dateKey;

    final semantic =
        '${cell.dateKey}: ${cell.taskCount} tasks, ${FormatUtils.formatDurationSummary(cell.focusSeconds)} focus';

    return Semantics(
      label: semantic,
      button: true,
      child: GestureDetector(
        onTap: () => widget.onTapDate(cell),
        child: Container(
          width: _cellSize,
          height: _cellSize,
          margin: const EdgeInsets.only(right: _cellGap, bottom: _cellGap),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(3),
            border: isSelected
                ? Border.all(color: colors.textPrimary, width: 1.6)
                : cell.isToday
                    ? Border.all(color: colors.accent, width: 1.3)
                    : (level == 0
                        ? Border.all(color: colors.divider, width: 0.6)
                        : null),
          ),
        ),
      ),
    );
  }
}
