import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../../shared/widgets/section_header.dart';
import 'progress_providers.dart';
import 'widgets/analytics_charts.dart';
import 'widgets/contribution_heatmap_card.dart';
import 'widgets/day_activity_sheet.dart';

/// Complete Progress & Analytics tab backed exclusively by Drift SQLite history.
class ProgressScreen extends ConsumerStatefulWidget {
  const ProgressScreen({super.key});

  @override
  ConsumerState<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends ConsumerState<ProgressScreen> {
  String? _selectedDateKey;

  @override
  Widget build(BuildContext context) {
    final dashboardAsync = ref.watch(progressDashboardProvider);
    final selectedYear = ref.watch(selectedProgressYearProvider);
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: dashboardAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
              child: FlowEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Unable to load Progress',
                description: '$error',
                action: FilledButton(
                  onPressed: () => ref.invalidate(progressDashboardProvider),
                  child: const Text('Retry'),
                ),
              ),
            ),
          ),
          data: (state) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.xl,
                AppSpacing.pageHorizontal,
                AppSpacing.xxl,
              ),
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.sm,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Progress', style: textTheme.headlineLarge),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          'Completion stats, focus insights, and activity map.',
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                    _YearNavigator(
                      year: selectedYear,
                      canGoNext: selectedYear < state.currentYear + 1,
                      canGoPrev: selectedYear > 2000,
                      onPrevious: () => ref
                          .read(selectedProgressYearProvider.notifier)
                          .shiftYear(-1),
                      onNext: () => ref
                          .read(selectedProgressYearProvider.notifier)
                          .shiftYear(1),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xxl),
                const SectionHeader(title: 'Overview'),
                const SizedBox(height: AppSpacing.md),
                ProgressOverviewCard(overview: state.overview),
                const SizedBox(height: AppSpacing.xxl),
                SectionHeader(
                  title: 'Contribution Heatmap',
                  trailing: state.selectedYear != state.currentYear
                      ? TextButton(
                          onPressed: () => ref
                              .read(selectedProgressYearProvider.notifier)
                              .setYear(state.currentYear),
                          child: Text(
                            '${state.currentYear}',
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.accent,
                            ),
                          ),
                        )
                      : null,
                ),
                const SizedBox(height: AppSpacing.md),
                ContributionHeatmapCard(
                  heatmap: state.heatmap,
                  selectedDateKey: _selectedDateKey,
                  onSelectMode: (mode) => ref
                      .read(selectedContributionModeProvider.notifier)
                      .setMode(mode),
                  onTapDate: (cell) {
                    setState(() => _selectedDateKey = cell.dateKey);
                    showProgressDayDetailSheet(context, cell.dateKey);
                  },
                ),
                const SizedBox(height: AppSpacing.xxl),
                const SectionHeader(title: 'Task Analytics'),
                const SizedBox(height: AppSpacing.md),
                TaskAnalyticsCard(
                  year: state.selectedYear,
                  data: state.taskAnalytics,
                ),
                const SizedBox(height: AppSpacing.xxl),
                const SectionHeader(title: 'Focus Analytics'),
                const SizedBox(height: AppSpacing.md),
                FocusAnalyticsCard(
                  year: state.selectedYear,
                  data: state.focusAnalytics,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _YearNavigator extends StatelessWidget {
  const _YearNavigator({
    required this.year,
    required this.canGoPrev,
    required this.canGoNext,
    required this.onPrevious,
    required this.onNext,
  });

  final int year;
  final bool canGoPrev;
  final bool canGoNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: colors.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Previous year',
            visualDensity: VisualDensity.compact,
            onPressed: canGoPrev ? onPrevious : null,
            icon: const Icon(Icons.chevron_left_rounded, size: 20),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            child: Text(
              '$year',
              style: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Next year',
            visualDensity: VisualDensity.compact,
            onPressed: canGoNext ? onNext : null,
            icon: const Icon(Icons.chevron_right_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}
