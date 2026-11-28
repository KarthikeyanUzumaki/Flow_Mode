import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/services/scoreboard_sync_service.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../domain/scoreboard_models.dart';
import 'scoreboard_providers.dart';

const List<FontFeature> _tabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

const List<ScoreboardCategory> _orderedCategories = <ScoreboardCategory>[
  ScoreboardCategory.overallPerformance,
  ScoreboardCategory.focusHours,
  ScoreboardCategory.tasksCompleted,
];

/// Flagship architectural podium & telemetry Leaderboard screen.
class ScoreboardScreen extends ConsumerWidget {
  const ScoreboardScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    final category = ref.read(scoreboardCategoryProvider);
    final filter = ref.read(scoreboardFilterProvider);
    await ref.read(scoreboardSyncServiceProvider).loadDashboard(
          category: category,
          filter: filter,
          forceRemotePublish: true,
        );
    ref.invalidate(scoreboardDashboardProvider);
  }

  void _copySquadCode(BuildContext context, String code) {
    unawaited(Clipboard.setData(ClipboardData(text: code)));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied squad code $code')),
    );
  }

  Future<void> _showSquadManagementSheet(
    BuildContext context,
    WidgetRef ref, {
    required List<SquadInfo> joinedSquads,
    required SquadInfo? activeSquad,
  }) async {
    final service = ref.read(scoreboardSyncServiceProvider);
    final result = await showModalBottomSheet<_SquadSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SquadManagementSheet(
        initialJoinedSquads: joinedSquads,
        initialActiveSquad: activeSquad,
        onCreateSquad: (name) async {
          final created = await service.createSquad(name);
          ref.invalidate(scoreboardDashboardProvider);
          return created;
        },
        onJoinSquad: (code) async {
          final joined = await service.joinSquadByCode(code);
          ref.invalidate(scoreboardDashboardProvider);
          return joined;
        },
        onSwitchSquad: (code) async {
          final switched = await service.switchActiveSquad(code);
          ref.invalidate(scoreboardDashboardProvider);
          return switched;
        },
        onLeaveSquad: (code) async {
          final nextActive = await service.leaveSquad(code);
          ref.invalidate(scoreboardDashboardProvider);
          return nextActive;
        },
      ),
    );
    if (!context.mounted || result == null) return;

    if (result.copiedCode != null) {
      _copySquadCode(context, result.copiedCode!);
      return;
    }

    if (result.joinedSquad != null) {
      final joined = result.joinedSquad!;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Joined ${joined.name} \u2022 ${joined.code}'),
        ),
      );
    }
  }

  void _showHeadToHeadSheet(
    BuildContext context, {
    required ScoreboardEntry currentUser,
    required ScoreboardEntry opponent,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _HeadToHeadComparisonSheet(
        currentUser: currentUser,
        opponent: opponent,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final category = ref.watch(scoreboardCategoryProvider);
    final filter = ref.watch(scoreboardFilterProvider);
    final dashboardAsync = ref.watch(scoreboardDashboardProvider);

    return Scaffold(
      body: dashboardAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
              child: FlowEmptyState(
                icon: Icons.emoji_events_outlined,
                title: 'Unable to load Leaderboard',
                description: '$error',
                action: FilledButton(
                  onPressed: () => ref.invalidate(scoreboardDashboardProvider),
                  child: const Text('Retry'),
                ),
              ),
            ),
          ),
        ),
        data: (data) {
          final entries = data.rankedEntries;
          final topThree = entries.take(3).toList();
          final remainder = entries.skip(3).toList();
          final leader = entries.isNotEmpty ? entries.first : null;
          final topMetric =
              leader != null ? leader.metricFor(category).toDouble() : 0.0;

          return RefreshIndicator(
            onRefresh: () => _refresh(ref),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: RepaintBoundary(
                    child: _HeroPodiumStage(
                      entries: topThree,
                      category: category,
                      filter: filter,
                      activeSquad: data.activeSquad,
                      onToggleFilter: () {
                        unawaited(HapticFeedback.selectionClick());
                        final next = filter == ScoreboardScopeFilter.allUsers
                            ? ScoreboardScopeFilter.friendsSquad
                            : ScoreboardScopeFilter.allUsers;
                        ref
                            .read(scoreboardFilterProvider.notifier)
                            .selectFilter(next);
                      },
                      onManageSquad: () => _showSquadManagementSheet(
                        context,
                        ref,
                        joinedSquads: data.joinedSquads,
                        activeSquad: data.activeSquad,
                      ),
                      onTapEntry: (entry) => _showHeadToHeadSheet(
                        context,
                        currentUser: data.currentUserEntry,
                        opponent: entry,
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.pageHorizontal,
                      AppSpacing.sm,
                      AppSpacing.pageHorizontal,
                      AppSpacing.lg,
                    ),
                    child: RepaintBoundary(
                      child: _UnifiedTelemetryCard(
                        selectedCategory: category,
                        currentUser: data.currentUserEntry,
                        currentRank: data.currentUserRank,
                        leader: leader,
                        isOfflineOrCached: data.isOfflineOrCached,
                        onSelectCategory: (selected) {
                          if (selected == category) return;
                          unawaited(HapticFeedback.selectionClick());
                          ref
                              .read(scoreboardCategoryProvider.notifier)
                              .selectCategory(selected);
                        },
                      ),
                    ),
                  ),
                ),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: RepaintBoundary(
                    child: _RankingsBottomTray(
                      remainder: remainder,
                      category: category,
                      topMetric: topMetric,
                      isOfflineOrCached: data.isOfflineOrCached,
                      isSignedIn: data.isSignedIn,
                      onTapEntry: (entry) => _showHeadToHeadSheet(
                        context,
                        currentUser: data.currentUserEntry,
                        opponent: entry,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HeroPodiumStage extends StatelessWidget {
  const _HeroPodiumStage({
    required this.entries,
    required this.category,
    required this.filter,
    required this.activeSquad,
    required this.onToggleFilter,
    required this.onManageSquad,
    required this.onTapEntry,
  });

  final List<ScoreboardEntry> entries;
  final ScoreboardCategory category;
  final ScoreboardScopeFilter filter;
  final SquadInfo? activeSquad;
  final VoidCallback onToggleFilter;
  final VoidCallback onManageSquad;
  final ValueChanged<ScoreboardEntry> onTapEntry;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final canPop = Navigator.of(context).canPop();
    final isSquadMode = filter == ScoreboardScopeFilter.friendsSquad;

    final first = entries.isNotEmpty ? entries[0] : null;
    final second = entries.length > 1 ? entries[1] : null;
    final third = entries.length > 2 ? entries[2] : null;

    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, 0.1),
          radius: 0.95,
          colors: <Color>[
            primary.withValues(alpha: 0.08),
            primary.withValues(alpha: 0.0),
          ],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageHorizontal,
            AppSpacing.md,
            AppSpacing.pageHorizontal,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (canPop) ...[
                        Material(
                          color: colors.surface,
                          shape: CircleBorder(
                            side: BorderSide(color: colors.divider),
                          ),
                          child: InkWell(
                            onTap: () => Navigator.of(context).maybePop(),
                            customBorder: const CircleBorder(),
                            child: const SizedBox(
                              width: 36,
                              height: 36,
                              child: Icon(Icons.arrow_back_rounded, size: 18),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Text(
                        'Leaderboard',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CompactScopePill(
                        isSquadMode: isSquadMode,
                        onTap: onToggleFilter,
                      ),
                      const SizedBox(width: 6),
                      _SquadCodeHeaderPill(
                        activeSquad: activeSquad,
                        onTap: onManageSquad,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeOutCubic,
                child: Row(
                  key: ValueKey('${category.name}_${filter.name}_${entries.map((e) => e.uid).join(",")}'),
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: _SteppedPedestalSlot(
                        rank: 2,
                        entry: second,
                        category: category,
                        avatarSize: 56,
                        pedestalHeight: 78,
                        onTapEntry: onTapEntry,
                        onTapInvite: onManageSquad,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _SteppedPedestalSlot(
                        rank: 1,
                        entry: first,
                        category: category,
                        avatarSize: 76,
                        pedestalHeight: 108,
                        onTapEntry: onTapEntry,
                        onTapInvite: onManageSquad,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _SteppedPedestalSlot(
                        rank: 3,
                        entry: third,
                        category: category,
                        avatarSize: 56,
                        pedestalHeight: 62,
                        onTapEntry: onTapEntry,
                        onTapInvite: onManageSquad,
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

class _CompactScopePill extends StatelessWidget {
  const _CompactScopePill({
    required this.isSquadMode,
    required this.onTap,
  });

  final bool isSquadMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: isSquadMode ? 'Friends Squad (tap for Global)' : 'Global (tap for Squad)',
      child: Material(
        color: isSquadMode ? colors.textPrimary : colors.surface,
        shape: StadiumBorder(
          side: BorderSide(
            color: isSquadMode ? colors.textPrimary : colors.divider,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('leaderboard_scope_toggle'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isSquadMode ? Icons.groups_outlined : Icons.public_rounded,
                  size: 14,
                  color: isSquadMode ? colors.background : colors.textPrimary,
                ),
                const SizedBox(width: 4),
                Text(
                  isSquadMode ? 'Squad' : 'Global',
                  style: textTheme.labelSmall?.copyWith(
                    color: isSquadMode ? colors.background : colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SquadCodeHeaderPill extends StatelessWidget {
  const _SquadCodeHeaderPill({
    required this.activeSquad,
    required this.onTap,
  });

  final SquadInfo? activeSquad;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final label = activeSquad != null
        ? '${activeSquad!.name} \u2022 ${activeSquad!.code}'
        : 'Create / Join Squad';

    return Tooltip(
      message: 'Manage squad',
      child: Material(
        color: colors.surface,
        shape: StadiumBorder(
          side: BorderSide(color: colors.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('leaderboard_squad_pill'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 7, 9, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: _tabularFigures,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.tune_rounded,
                    size: 13,
                    color: colors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SteppedPedestalSlot extends StatelessWidget {
  const _SteppedPedestalSlot({
    required this.rank,
    required this.entry,
    required this.category,
    required this.avatarSize,
    required this.pedestalHeight,
    required this.onTapEntry,
    required this.onTapInvite,
  });

  final int rank;
  final ScoreboardEntry? entry;
  final ScoreboardCategory category;
  final double avatarSize;
  final double pedestalHeight;
  final ValueChanged<ScoreboardEntry> onTapEntry;
  final VoidCallback onTapInvite;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    final isFirst = rank == 1;

    if (entry == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTapInvite,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: avatarSize,
                    height: avatarSize,
                    child: CustomPaint(
                      painter: _DashedCirclePainter(color: colors.divider),
                      child: Center(
                        child: Icon(
                          Icons.add_rounded,
                          size: 20,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '+ Invite',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
              ),
            ),
          ),
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: Container(
              height: pedestalHeight,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    colors.surfaceSubtle.withValues(alpha: 0.7),
                    Colors.transparent,
                  ],
                ),
                border: Border(
                  top: BorderSide(color: colors.divider, width: 1.2),
                ),
              ),
              alignment: const Alignment(0, -0.45),
              child: Text(
                '$rank',
                style: textTheme.labelLarge?.copyWith(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: _tabularFigures,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final item = entry!;
    final Widget avatarNode = isFirst
        ? Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: primary, width: 2),
            ),
            child: UserAvatar(
              photoUrl: item.photoUrl,
              displayName: item.displayName,
              size: avatarSize,
              borderWidth: 1.5,
              borderColor: primary.withValues(alpha: 0.45),
            ),
          )
        : UserAvatar(
            photoUrl: item.photoUrl,
            displayName: item.displayName,
            size: avatarSize,
            borderWidth: 1.5,
            borderColor: item.isCurrentUser ? colors.textPrimary : colors.divider,
          );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTapEntry(item),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              avatarNode,
              Positioned(
                bottom: -8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isFirst ? primary : colors.textPrimary,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    border: Border.all(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    '$rank',
                    style: textTheme.labelSmall?.copyWith(
                      color: isFirst
                          ? Theme.of(context).colorScheme.onPrimary
                          : colors.background,
                      fontWeight: FontWeight.w700,
                      fontFeatures: _tabularFigures,
                      height: 1.15,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            item.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              fontWeight: isFirst ? FontWeight.w700 : FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              item.formattedMetricFor(category),
              style: (isFirst ? textTheme.titleMedium : textTheme.titleSmall)
                  ?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: _tabularFigures,
                color: isFirst ? primary : colors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: Container(
              height: pedestalHeight,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    isFirst
                        ? primary.withValues(alpha: 0.14)
                        : colors.surfaceSubtle.withValues(alpha: 0.9),
                    Colors.transparent,
                  ],
                ),
                border: Border(
                  top: BorderSide(
                    color: isFirst
                        ? primary.withValues(alpha: 0.55)
                        : colors.divider,
                    width: isFirst ? 1.5 : 1.0,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UnifiedTelemetryCard extends StatelessWidget {
  const _UnifiedTelemetryCard({
    required this.selectedCategory,
    required this.currentUser,
    required this.currentRank,
    required this.leader,
    required this.isOfflineOrCached,
    required this.onSelectCategory,
  });

  final ScoreboardCategory selectedCategory;
  final ScoreboardEntry currentUser;
  final int currentRank;
  final ScoreboardEntry? leader;
  final bool isOfflineOrCached;
  final ValueChanged<ScoreboardCategory> onSelectCategory;

  String _momentumLabel() {
    if (currentRank == 1 || leader == null) {
      return 'Leading the board';
    }
    return switch (selectedCategory) {
      ScoreboardCategory.overallPerformance => () {
          final diff = math.max(0, leader!.overallScore - currentUser.overallScore);
          return '$diff pts behind #1';
        }(),
      ScoreboardCategory.focusHours => () {
          final diff = math.max(0, leader!.focusMinutes - currentUser.focusMinutes);
          return '${ScoreboardCalculator.formatFocusDuration(diff)} behind #1';
        }(),
      ScoreboardCategory.tasksCompleted => () {
          final diff =
              math.max(0, leader!.tasksCompleted - currentUser.tasksCompleted);
          return '$diff ${diff == 1 ? 'task' : 'tasks'} behind #1';
        }(),
    };
  }

  String _unitSubtitle() {
    return switch (selectedCategory) {
      ScoreboardCategory.overallPerformance => 'Overall Score',
      ScoreboardCategory.focusHours => 'Focus Hours',
      ScoreboardCategory.tasksCompleted => 'Tasks Completed',
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final selectedIndex = _orderedCategories.indexOf(selectedCategory);
    final alignX = selectedIndex == 0
        ? -1.0
        : (selectedIndex == 1 ? 0.0 : 1.0);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 42,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: colors.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: Border.all(color: colors.divider),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final pillWidth = constraints.maxWidth / _orderedCategories.length;
                return Stack(
                  children: [
                    AnimatedAlign(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment(alignX, 0),
                      child: Container(
                        width: pillWidth,
                        height: double.infinity,
                        decoration: BoxDecoration(
                          color: colors.textPrimary,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        for (final cat in _orderedCategories)
                          Expanded(
                            child: GestureDetector(
                              key: ValueKey('scoreboard_category_${cat.name}'),
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onSelectCategory(cat),
                              child: Center(
                                child: Text(
                                  cat.shortLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: cat == selectedCategory
                                        ? colors.background
                                        : colors.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accentSoft,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                          child: Text(
                            'Rank #$currentRank',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w700,
                              fontFeatures: _tabularFigures,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _unitSubtitle(),
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Text(
                        currentUser.formattedMetricFor(selectedCategory),
                        key: ValueKey('${selectedCategory.name}_hero'),
                        style: textTheme.headlineMedium?.copyWith(
                          fontSize: 32,
                          height: 1.05,
                          fontWeight: FontWeight.w700,
                          fontFeatures: _tabularFigures,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        border: Border.all(color: colors.divider),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.local_fire_department_rounded,
                            size: 14,
                            color: colors.accent,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${currentUser.currentStreakDays}d',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w700,
                              fontFeatures: _tabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _momentumLabel(),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w500,
                        fontFeatures: _tabularFigures,
                      ),
                    ),
                    if (isOfflineOrCached)
                      Text(
                        'Live local sync',
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary.withValues(alpha: 0.75),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RankingsBottomTray extends StatelessWidget {
  const _RankingsBottomTray({
    required this.remainder,
    required this.category,
    required this.topMetric,
    required this.isOfflineOrCached,
    required this.isSignedIn,
    required this.onTapEntry,
  });

  final List<ScoreboardEntry> remainder;
  final ScoreboardCategory category;
  final double topMetric;
  final bool isOfflineOrCached;
  final bool isSignedIn;
  final ValueChanged<ScoreboardEntry> onTapEntry;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.divider)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageHorizontal,
              AppSpacing.md,
              AppSpacing.pageHorizontal,
              AppSpacing.xxl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.divider,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (remainder.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isOfflineOrCached
                              ? Icons.cloud_off_rounded
                              : Icons.groups_outlined,
                          size: 18,
                          color: colors.textSecondary,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Flexible(
                          child: Text(
                            isSignedIn
                                ? 'Share your squad code to fill ranks #4 and beyond.'
                                : 'Sign in via Settings to compete with friends.',
                            textAlign: TextAlign.center,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Column(
                    children: [
                      for (var i = 0; i < remainder.length; i++) ...[
                        RepaintBoundary(
                          child: _TrayRankRow(
                            rank: i + 4,
                            entry: remainder[i],
                            category: category,
                            topMetric: topMetric,
                            onTap: () => onTapEntry(remainder[i]),
                          ),
                        ),
                        if (i < remainder.length - 1)
                          const SizedBox(height: AppSpacing.sm),
                      ],
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrayRankRow extends StatelessWidget {
  const _TrayRankRow({
    required this.rank,
    required this.entry,
    required this.category,
    required this.topMetric,
    required this.onTap,
  });

  final int rank;
  final ScoreboardEntry entry;
  final ScoreboardCategory category;
  final double topMetric;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final entryValue = entry.metricFor(category).toDouble();
    final ratio =
        topMetric > 0 ? (entryValue / topMetric).clamp(0.0, 1.0) : 0.0;
    final paddedRank = rank.toString().padLeft(2, '0');

    return Material(
      color: entry.isCurrentUser
          ? colors.accentSoft.withValues(alpha: 0.45)
          : colors.background,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: entry.isCurrentUser ? colors.accent : colors.divider,
              width: entry.isCurrentUser ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  paddedRank,
                  style: textTheme.labelLarge?.copyWith(
                    color:
                        entry.isCurrentUser ? colors.accent : colors.textSecondary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: _tabularFigures,
                  ),
                ),
              ),
              UserAvatar(
                photoUrl: entry.photoUrl,
                displayName: entry.displayName,
                size: 42,
                borderColor: entry.isCurrentUser ? colors.accent : null,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.isCurrentUser
                          ? '${entry.displayName} (You)'
                          : entry.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${entry.tasksCompleted} ${entry.tasksCompleted == 1 ? 'task' : 'tasks'} \u2022 ${entry.formattedFocusDuration}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                        fontFeatures: _tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                width: 68,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      entry.formattedMetricFor(category),
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: _tabularFigures,
                        color: entry.isCurrentUser
                            ? colors.accent
                            : colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: SizedBox(
                        height: 3,
                        child: LinearProgressIndicator(
                          value: ratio,
                          backgroundColor: colors.divider,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            entry.isCurrentUser
                                ? colors.accent
                                : colors.textPrimary,
                          ),
                        ),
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

class _HeadToHeadComparisonSheet extends StatelessWidget {
  const _HeadToHeadComparisonSheet({
    required this.currentUser,
    required this.opponent,
  });

  final ScoreboardEntry currentUser;
  final ScoreboardEntry opponent;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.divider)),
        ),
        child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageHorizontal,
            AppSpacing.md,
            AppSpacing.pageHorizontal,
            AppSpacing.xxl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'You vs. ${opponent.displayName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Column(
                    children: [
                      UserAvatar(
                        photoUrl: currentUser.photoUrl,
                        displayName: currentUser.displayName,
                        size: 52,
                        borderColor: colors.accent,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'You',
                        style: textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.accent,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'VS',
                    style: textTheme.labelLarge?.copyWith(
                      color: colors.textSecondary,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Column(
                    children: [
                      UserAvatar(
                        photoUrl: opponent.photoUrl,
                        displayName: opponent.displayName,
                        size: 52,
                        borderColor: colors.textPrimary,
                      ),
                      const SizedBox(height: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 110),
                        child: Text(
                          opponent.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              _ComparisonMetricRow(
                label: 'Overall Score',
                leftValue: currentUser.overallScore.toDouble(),
                rightValue: opponent.overallScore.toDouble(),
                leftText: '${currentUser.overallScore}',
                rightText: '${opponent.overallScore}',
              ),
              const SizedBox(height: AppSpacing.md),
              _ComparisonMetricRow(
                label: 'Tasks Completed',
                leftValue: currentUser.tasksCompleted.toDouble(),
                rightValue: opponent.tasksCompleted.toDouble(),
                leftText: '${currentUser.tasksCompleted}',
                rightText: '${opponent.tasksCompleted}',
              ),
              const SizedBox(height: AppSpacing.md),
              _ComparisonMetricRow(
                label: 'Focus Hours',
                leftValue: currentUser.focusMinutes.toDouble(),
                rightValue: opponent.focusMinutes.toDouble(),
                leftText: currentUser.formattedFocusDuration,
                rightText: opponent.formattedFocusDuration,
              ),
              const SizedBox(height: AppSpacing.md),
              _ComparisonMetricRow(
                label: 'Streak',
                leftValue: currentUser.currentStreakDays.toDouble(),
                rightValue: opponent.currentStreakDays.toDouble(),
                leftText: '${currentUser.currentStreakDays}d',
                rightText: '${opponent.currentStreakDays}d',
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}

class _ComparisonMetricRow extends StatelessWidget {
  const _ComparisonMetricRow({
    required this.label,
    required this.leftValue,
    required this.rightValue,
    required this.leftText,
    required this.rightText,
  });

  final String label;
  final double leftValue;
  final double rightValue;
  final String leftText;
  final String rightText;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final peak = math.max(leftValue, rightValue);
    final leftRatio = peak > 0 ? (leftValue / peak).clamp(0.0, 1.0) : 0.0;
    final rightRatio = peak > 0 ? (rightValue / peak).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              leftText,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: _tabularFigures,
                color: colors.accent,
              ),
            ),
            Expanded(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: textTheme.labelMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
            Text(
              rightText,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: _tabularFigures,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: ClipRRect(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(AppRadii.pill),
                  ),
                  child: Container(
                    height: 6,
                    color: colors.surfaceSubtle,
                    alignment: Alignment.centerRight,
                    child: FractionallySizedBox(
                      widthFactor: leftRatio,
                      child: Container(color: colors.accent),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ClipRRect(
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(AppRadii.pill),
                  ),
                  child: Container(
                    height: 6,
                    color: colors.surfaceSubtle,
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: rightRatio,
                      child: Container(color: colors.textPrimary),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SquadSheetResult {
  const _SquadSheetResult({
    this.copiedCode,
    this.joinedSquad,
  });

  final String? copiedCode;
  final SquadInfo? joinedSquad;
}

class _UpperCaseAlphanumericFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final filtered =
        newValue.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final clipped =
        filtered.length > 7 ? filtered.substring(0, 7) : filtered;
    return TextEditingValue(
      text: clipped,
      selection: TextSelection.collapsed(offset: clipped.length),
    );
  }
}

class _SquadManagementSheet extends StatefulWidget {
  const _SquadManagementSheet({
    required this.initialJoinedSquads,
    required this.initialActiveSquad,
    required this.onCreateSquad,
    required this.onJoinSquad,
    required this.onSwitchSquad,
    required this.onLeaveSquad,
  });

  final List<SquadInfo> initialJoinedSquads;
  final SquadInfo? initialActiveSquad;
  final Future<SquadInfo> Function(String squadName) onCreateSquad;
  final Future<SquadInfo> Function(String rawCode) onJoinSquad;
  final Future<SquadInfo?> Function(String code) onSwitchSquad;
  final Future<SquadInfo?> Function(String code) onLeaveSquad;

  @override
  State<_SquadManagementSheet> createState() => _SquadManagementSheetState();
}

class _SquadManagementSheetState extends State<_SquadManagementSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _codeController;
  late List<SquadInfo> _joinedSquads;
  SquadInfo? _activeSquad;
  String? _createError;
  String? _joinError;
  bool _isCreating = false;
  bool _isJoining = false;
  bool _isMutatingTeam = false;

  @override
  void initState() {
    super.initState();
    _joinedSquads = List<SquadInfo>.from(widget.initialJoinedSquads);
    _activeSquad = widget.initialActiveSquad;
    _nameController = TextEditingController();
    _codeController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _dismiss([_SquadSheetResult? result]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(result);
  }

  void _upsertLocalTeam(SquadInfo squad) {
    final idx = _joinedSquads.indexWhere((s) => s.code == squad.code);
    if (idx >= 0) {
      _joinedSquads[idx] = squad;
    } else {
      _joinedSquads.add(squad);
    }
    _activeSquad = squad;
  }

  Future<void> _handleSwitchTeam(SquadInfo squad) async {
    if (_isMutatingTeam || _activeSquad?.code == squad.code) return;
    setState(() => _isMutatingTeam = true);
    try {
      final switched = await widget.onSwitchSquad(squad.code);
      if (!mounted) return;
      setState(() {
        _activeSquad = switched ?? squad;
        _isMutatingTeam = false;
      });
    } finally {
      if (mounted) {
        setState(() => _isMutatingTeam = false);
      }
    }
  }

  Future<void> _handleLeaveTeam(SquadInfo squad) async {
    if (_isMutatingTeam) return;
    setState(() => _isMutatingTeam = true);
    try {
      final nextActive = await widget.onLeaveSquad(squad.code);
      if (!mounted) return;
      setState(() {
        _joinedSquads.removeWhere((s) => s.code == squad.code);
        _activeSquad = nextActive;
        _isMutatingTeam = false;
      });
    } finally {
      if (mounted) {
        setState(() => _isMutatingTeam = false);
      }
    }
  }

  Future<void> _handleCreate() async {
    if (_isCreating || _isJoining) return;
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _createError = 'Enter a squad name.';
      });
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _createError = null;
      _isCreating = true;
    });

    try {
      final created = await widget.onCreateSquad(trimmed);
      if (!mounted) return;
      _nameController.clear();
      setState(() {
        _upsertLocalTeam(created);
        _isCreating = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _createError = e is ArgumentError ? '${e.message}' : '$e';
        _isCreating = false;
      });
    }
  }

  Future<void> _handleJoin() async {
    if (_isCreating || _isJoining) return;
    final normalized = ScoreboardCalculator.normalizeSquadCode(
      _codeController.text,
    );
    if (normalized == null) {
      setState(() {
        _joinError = 'Enter 7 letters or numbers.';
      });
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _joinError = null;
      _isJoining = true;
    });

    try {
      final joined = await widget.onJoinSquad(normalized);
      if (!mounted) return;
      _dismiss(_SquadSheetResult(joinedSquad: joined));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _joinError = e is ArgumentError ? '${e.message}' : '$e';
        _isJoining = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final squad = _activeSquad;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(top: BorderSide(color: colors.divider)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.pageHorizontal,
          AppSpacing.sm,
          AppSpacing.pageHorizontal,
          AppSpacing.xl + bottomInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Friends Squad',
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => _dismiss(),
                  child: const Text('Done'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Belong to one or many teams at once. Switch active team view or share a 7-character invite code.',
              style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
            ),
            if (_joinedSquads.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Text(
                'YOUR TEAMS',
                style: textTheme.labelSmall?.copyWith(
                  color: colors.textSecondary,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final team in _joinedSquads) ...[
                Builder(
                  builder: (context) {
                    final isActive = squad?.code == team.code;
                    return Container(
                      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isActive ? primary : colors.divider,
                          width: isActive ? 1.5 : 1,
                        ),
                      ),
                      child: InkWell(
                        key: ValueKey('team_row_${team.code}'),
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _handleSwitchTeam(team),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.sm,
                            AppSpacing.xs,
                            AppSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isActive
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_off_rounded,
                                size: 20,
                                color:
                                    isActive ? primary : colors.textSecondary,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      team.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      team.code,
                                      key: isActive
                                          ? const ValueKey('active_squad_code_text')
                                          : null,
                                      style: textTheme.labelMedium?.copyWith(
                                        color: isActive
                                            ? primary
                                            : colors.textSecondary,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: _tabularFigures,
                                        letterSpacing: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Copy 7-Digit Code',
                                onPressed: () =>
                                    _dismiss(_SquadSheetResult(copiedCode: team.code)),
                                icon: const Icon(Icons.copy_rounded, size: 18),
                              ),
                              IconButton(
                                key: ValueKey('leave_squad_${team.code}'),
                                tooltip: 'Leave squad',
                                onPressed: _isMutatingTeam
                                    ? null
                                    : () => _handleLeaveTeam(team),
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: colors.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Create New Team',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    key: const ValueKey('squad_name_field'),
                    controller: _nameController,
                    maxLength: 32,
                    textCapitalization: TextCapitalization.words,
                    onSubmitted: (_) => _handleCreate(),
                    decoration: InputDecoration(
                      labelText: 'Team Name',
                      hintText: 'e.g. Embed Crew',
                      errorText: _createError,
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton(
                    key: const ValueKey('create_squad_button'),
                    onPressed: _isCreating ? null : _handleCreate,
                    child: _isCreating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Create Squad & Generate 7-Digit Code'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: colors.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Join by 7-Digit Code',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextField(
                    key: const ValueKey('join_squad_code_field'),
                    controller: _codeController,
                    maxLength: 7,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: <TextInputFormatter>[
                      _UpperCaseAlphanumericFormatter(),
                    ],
                    style: textTheme.titleMedium?.copyWith(
                      fontFeatures: _tabularFigures,
                      letterSpacing: 1.5,
                      fontWeight: FontWeight.w600,
                    ),
                    onSubmitted: (_) => _handleJoin(),
                    decoration: InputDecoration(
                      labelText: '7-character Squad Code',
                      hintText: 'A7K9M2X',
                      errorText: _joinError,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton(
                    key: const ValueKey('join_squad_button'),
                    onPressed: _isJoining ? null : _handleJoin,
                    child: _isJoining
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Join Squad'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2 - 1;
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    const dashCount = 16;
    const sweep = (2 * math.pi) / dashCount;
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        i * sweep,
        sweep * 0.55,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DashedCirclePainter oldDelegate) =>
      oldDelegate.color != color;
}
