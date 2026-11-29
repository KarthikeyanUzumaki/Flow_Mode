import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_tokens.dart';
import '../../core/services/scoreboard_sync_service.dart';
import '../../shared/widgets/flow_empty_state.dart';
import '../../shared/widgets/user_avatar.dart';
import '../scoreboard/domain/scoreboard_models.dart';
import '../scoreboard/presentation/scoreboard_providers.dart';

const List<FontFeature> _tabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

/// Minimalist, high-contrast Squad-Only Leaderboard streaming real-time member
/// stats from `squads/{activeSquadCode}/members`.
class LeaderboardScreen extends ConsumerStatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  ConsumerState<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends ConsumerState<LeaderboardScreen> {
  String? _lastShownKickedSquad;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      unawaited(
        ref.read(scoreboardSyncServiceProvider).syncStatsToAllJoinedSquads(),
      );
    });
  }

  Future<void> _refresh() async {
    await ref
        .read(scoreboardSyncServiceProvider)
        .syncStatsToAllJoinedSquads();
    ref.invalidate(scoreboardDashboardProvider);
  }

  void _copyInviteCode(BuildContext context, String code) {
    unawaited(Clipboard.setData(ClipboardData(text: code)));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied squad code $code')),
    );
  }

  Future<void> _showCreateSquadDialog(BuildContext context) async {
    final service = ref.read(scoreboardSyncServiceProvider);
    final created = await showDialog<SquadInfo>(
      context: context,
      builder: (_) => _CreateSquadDialog(
        onCreate: (name) async {
          final squad = await service.createSquad(name);
          ref.invalidate(scoreboardDashboardProvider);
          return squad;
        },
      ),
    );
    if (!context.mounted || created == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Created ${created.name} \u2022 ${created.code}')),
    );
  }

  Future<void> _showJoinSquadDialog(BuildContext context) async {
    final service = ref.read(scoreboardSyncServiceProvider);
    final joined = await showDialog<SquadInfo>(
      context: context,
      builder: (_) => _JoinSquadDialog(
        onJoin: (code) async {
          final squad = await service.joinSquad(code);
          ref.invalidate(scoreboardDashboardProvider);
          return squad;
        },
      ),
    );
    if (!context.mounted || joined == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Joined ${joined.name} \u2022 ${joined.code}')),
    );
  }

  Future<void> _showAddSquadPickerSheet(BuildContext context) async {
    final action = await showModalBottomSheet<_SquadPickerAction>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final colors = ctx.flowColors;
        final textTheme = Theme.of(ctx).textTheme;
        return Container(
          decoration: BoxDecoration(
            color: Theme.of(ctx).scaffoldBackgroundColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border(top: BorderSide(color: colors.divider)),
          ),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageHorizontal,
            AppSpacing.md,
            AppSpacing.pageHorizontal,
            AppSpacing.xl,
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
              Text(
                'Add a Squad',
                style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Create a private squad or join friends using a 7-character code.',
                style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                key: const ValueKey('picker_create_squad_button'),
                onPressed: () =>
                    Navigator.of(ctx).pop(_SquadPickerAction.create),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Create Squad'),
              ),
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton.icon(
                key: const ValueKey('picker_join_squad_button'),
                onPressed: () =>
                    Navigator.of(ctx).pop(_SquadPickerAction.join),
                icon: const Icon(Icons.group_add_outlined, size: 18),
                label: const Text('Join Squad'),
              ),
            ],
          ),
        );
      },
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case _SquadPickerAction.create:
        await _showCreateSquadDialog(context);
      case _SquadPickerAction.join:
        await _showJoinSquadDialog(context);
    }
  }

  Future<void> _switchSquad(String code) async {
    await ref.read(scoreboardSyncServiceProvider).switchActiveSquad(code);
    ref.invalidate(scoreboardDashboardProvider);
  }

  Future<void> _leaveActiveSquad(BuildContext context, SquadInfo squad) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text('Leave ${squad.name}?'),
        content: const Text(
          'Your stats will be removed from this squad leaderboard.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Leave Squad'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    await ref.read(scoreboardSyncServiceProvider).leaveSquad(squad.code);
    ref.invalidate(scoreboardDashboardProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Left ${squad.name}')),
    );
  }

  Future<void> _confirmKickMember(
    BuildContext context, {
    required SquadInfo squad,
    required ScoreboardEntry member,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text('Remove ${member.displayName} from ${squad.name}?'),
        content: const Text(
          'They will lose access to this squad leaderboard unless they rejoin with the invite code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm_kick_member_button'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await ref.read(scoreboardSyncServiceProvider).kickMember(
            squadCode: squad.code,
            targetMemberUid: member.uid,
          );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removed ${member.displayName} from ${squad.name}')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not remove member: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final dashboardAsync = ref.watch(scoreboardDashboardProvider);
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      body: SafeArea(
        child: dashboardAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
              child: FlowEmptyState(
                icon: Icons.groups_outlined,
                title: 'Unable to load Squad Leaderboard',
                description: '$error',
                action: FilledButton(
                  onPressed: () => ref.invalidate(scoreboardDashboardProvider),
                  child: const Text('Retry'),
                ),
              ),
            ),
          ),
          data: (data) {
            final kickedName = data.kickedFromSquadName;
            if (kickedName != null && kickedName != _lastShownKickedSquad) {
              _lastShownKickedSquad = kickedName;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'You were removed from $kickedName by the squad leader.',
                    ),
                  ),
                );
              });
            }

            final activeSquad = data.activeSquad;
            final currentUid = data.currentUserEntry.uid;
            final isLeader = activeSquad != null &&
                (activeSquad.effectiveLeaderUid == currentUid ||
                    data.currentUserEntry.isLeader);

            final entries = data.rankedEntries;
            final leaderEntry = entries.isNotEmpty ? entries.first : null;
            final useTasksAsRatio =
                leaderEntry == null || leaderEntry.focusMinutes <= 0;
            final maxMetric = leaderEntry == null
                ? 0
                : (useTasksAsRatio
                    ? leaderEntry.tasksCompleted
                    : leaderEntry.focusMinutes);

            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.pageHorizontal,
                  AppSpacing.md,
                  AppSpacing.pageHorizontal,
                  AppSpacing.xxl,
                ),
                children: [
                  Row(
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
                      Expanded(
                        child: Text(
                          'Squad Leaderboard',
                          style: textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  if (activeSquad == null)
                    _EmptySquadCard(
                      onCreateSquad: () => _showCreateSquadDialog(context),
                      onJoinSquad: () => _showJoinSquadDialog(context),
                    )
                  else ...[
                    RepaintBoundary(
                      child: _SquadHeaderCard(
                        joinedSquads: data.joinedSquads,
                        activeSquad: activeSquad,
                        memberCount: entries.length,
                        isLeader: isLeader,
                        isOfflineOrCached: data.isOfflineOrCached,
                        syncError: data.syncError,
                        onSelectSquad: _switchSquad,
                        onAddSquad: () => _showAddSquadPickerSheet(context),
                        onCopyCode: () =>
                            _copyInviteCode(context, activeSquad.code),
                        onLeaveSquad: () =>
                            _leaveActiveSquad(context, activeSquad),
                      ),
                    ),
                    if (entries.length >= 2) ...[
                      const SizedBox(height: AppSpacing.lg),
                      RepaintBoundary(
                        child: _TopPodiumSpotlight(
                          entries: entries.take(3).toList(growable: false),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    if (entries.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.xl),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: colors.divider),
                        ),
                        child: Text(
                          'Waiting for squad stats...',
                          textAlign: TextAlign.center,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < entries.length; i++) ...[
                        RepaintBoundary(
                          child: _SquadMemberRow(
                            rank: i + 1,
                            entry: entries[i],
                            isSquadLeader: entries[i].isLeader ||
                                (activeSquad.effectiveLeaderUid != null &&
                                    entries[i].uid ==
                                        activeSquad.effectiveLeaderUid),
                            progressRatio: maxMetric > 0
                                ? ((useTasksAsRatio
                                            ? entries[i].tasksCompleted
                                            : entries[i].focusMinutes) /
                                        maxMetric)
                                    .clamp(0.0, 1.0)
                                : 0.0,
                            canKick: isLeader && !entries[i].isCurrentUser,
                            onKick: () => _confirmKickMember(
                              context,
                              squad: activeSquad,
                              member: entries[i],
                            ),
                          ),
                        ),
                        if (i < entries.length - 1)
                          const SizedBox(height: AppSpacing.sm),
                      ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

enum _SquadPickerAction { create, join }

class _EmptySquadCard extends StatelessWidget {
  const _EmptySquadCard({
    required this.onCreateSquad,
    required this.onJoinSquad,
  });

  final VoidCallback onCreateSquad;
  final VoidCallback onJoinSquad;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.groups_outlined,
                size: 28,
                color: colors.accent,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'No Squad Joined Yet',
            textAlign: TextAlign.center,
            style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Create a private squad to get a 7-character invite code, or join friends with theirs.',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.icon(
            key: const ValueKey('empty_create_squad_button'),
            onPressed: onCreateSquad,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Create Squad'),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            key: const ValueKey('empty_join_squad_button'),
            onPressed: onJoinSquad,
            icon: const Icon(Icons.group_add_outlined, size: 18),
            label: const Text('Join Squad'),
          ),
        ],
      ),
    );
  }
}

class _SquadHeaderCard extends StatelessWidget {
  const _SquadHeaderCard({
    required this.joinedSquads,
    required this.activeSquad,
    required this.memberCount,
    required this.isLeader,
    required this.isOfflineOrCached,
    required this.syncError,
    required this.onSelectSquad,
    required this.onAddSquad,
    required this.onCopyCode,
    required this.onLeaveSquad,
  });

  final List<SquadInfo> joinedSquads;
  final SquadInfo activeSquad;
  final int memberCount;
  final bool isLeader;
  final bool isOfflineOrCached;
  final String? syncError;
  final ValueChanged<String> onSelectSquad;
  final VoidCallback onAddSquad;
  final VoidCallback onCopyCode;
  final VoidCallback onLeaveSquad;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (joinedSquads.length > 1) ...[
                for (final squad in joinedSquads) ...[
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.xs),
                    child: ChoiceChip(
                      key: ValueKey('squad_pill_${squad.code}'),
                      label: Text(squad.name),
                      selected: squad.code == activeSquad.code,
                      onSelected: (_) => onSelectSquad(squad.code),
                    ),
                  ),
                ],
              ],
              Material(
                color: colors.surface,
                shape: StadiumBorder(
                  side: BorderSide(color: colors.divider),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('add_another_squad_button'),
                  onTap: onAddSquad,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_rounded,
                          size: 16,
                          color: colors.textPrimary,
                        ),
                        if (joinedSquads.length <= 1) ...[
                          const SizedBox(width: 4),
                          Text(
                            'New Squad',
                            style: textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: colors.divider),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            activeSquad.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (isLeader) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accentSoft,
                              borderRadius:
                                  BorderRadius.circular(AppRadii.pill),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.workspace_premium_rounded,
                                  size: 13,
                                  color: colors.accent,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  'Leader',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colors.accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Material(
                          color: colors.surfaceSubtle,
                          shape: StadiumBorder(
                            side: BorderSide(color: colors.divider),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('copy_invite_code_chip'),
                            onTap: onCopyCode,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    activeSquad.code,
                                    style: textTheme.labelMedium?.copyWith(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: _tabularFigures,
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.copy_rounded,
                                    size: 13,
                                    color: colors.textSecondary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Tap to copy',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            border: Border.all(color: colors.divider),
                          ),
                          child: Text(
                            '$memberCount / $kMaxSquadMembers members',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.textSecondary,
                              fontWeight: FontWeight.w600,
                              fontFeatures: _tabularFigures,
                            ),
                          ),
                        ),
                        if (syncError != null)
                          Text(
                            syncError!,
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.danger,
                            ),
                          )
                        else if (isOfflineOrCached)
                          Text(
                            'Offline cache',
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                key: const ValueKey('squad_header_menu'),
                tooltip: 'Squad options',
                onSelected: (value) {
                  if (value == 'leave') {
                    onLeaveSquad();
                  }
                },
                itemBuilder: (_) => const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'leave',
                    child: Row(
                      children: [
                        Icon(Icons.logout_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('Leave Squad'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TopPodiumSpotlight extends StatelessWidget {
  const _TopPodiumSpotlight({required this.entries});

  final List<ScoreboardEntry> entries;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final first = entries[0];
    final second = entries.length > 1 ? entries[1] : null;
    final third = entries.length > 2 ? entries[2] : null;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'TOP PERFORMERS',
            style: textTheme.labelSmall?.copyWith(
              color: colors.textSecondary,
              letterSpacing: 1.0,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: second != null
                    ? _PodiumSpot(rank: 2, entry: second, avatarSize: 48)
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _PodiumSpot(rank: 1, entry: first, avatarSize: 60),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: third != null
                    ? _PodiumSpot(rank: 3, entry: third, avatarSize: 48)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PodiumSpot extends StatelessWidget {
  const _PodiumSpot({
    required this.rank,
    required this.entry,
    required this.avatarSize,
  });

  final int rank;
  final ScoreboardEntry entry;
  final double avatarSize;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isFirst = rank == 1;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: isFirst
            ? colors.accentSoft.withValues(alpha: 0.45)
            : colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isFirst ? colorScheme.primary : colors.divider,
          width: isFirst ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              UserAvatar(
                photoUrl: entry.photoUrl,
                displayName: entry.displayName,
                size: avatarSize,
                borderWidth: isFirst ? 2.0 : 1.5,
                borderColor:
                    isFirst ? colorScheme.primary : colors.divider,
              ),
              Positioned(
                bottom: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: isFirst ? colorScheme.primary : colors.textPrimary,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Text(
                    '#$rank',
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: isFirst
                          ? colorScheme.onPrimary
                          : colors.background,
                      fontWeight: FontWeight.w700,
                      fontFeatures: _tabularFigures,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            entry.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            entry.formattedFocusDuration,
            style: textTheme.titleSmall?.copyWith(
              color: isFirst ? colorScheme.primary : colors.textPrimary,
              fontWeight: FontWeight.w700,
              fontFeatures: _tabularFigures,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 2,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${entry.tasksCompleted}t',
                style: textTheme.labelSmall?.copyWith(
                  color: colors.textSecondary,
                  fontFeatures: _tabularFigures,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.local_fire_department_rounded,
                    size: 12,
                    color: colors.accent,
                  ),
                  Text(
                    '${entry.currentStreakDays}d',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: _tabularFigures,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SquadMemberRow extends StatelessWidget {
  const _SquadMemberRow({
    required this.rank,
    required this.entry,
    required this.isSquadLeader,
    required this.progressRatio,
    required this.canKick,
    required this.onKick,
  });

  final int rank;
  final ScoreboardEntry entry;
  final bool isSquadLeader;
  final double progressRatio;
  final bool canKick;
  final VoidCallback onKick;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isFirst = rank == 1;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: entry.isCurrentUser
            ? colors.accentSoft.withValues(alpha: 0.45)
            : colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: entry.isCurrentUser
              ? colors.accent
              : (isFirst ? colorScheme.primary : colors.divider),
          width: (entry.isCurrentUser || isFirst) ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isFirst ? colorScheme.primary : colors.surfaceSubtle,
              shape: BoxShape.circle,
              border: Border.all(
                color: isFirst ? colorScheme.primary : colors.divider,
              ),
            ),
            child: Text(
              '#$rank',
              style: textTheme.labelSmall?.copyWith(
                color: isFirst ? colorScheme.onPrimary : colors.textPrimary,
                fontWeight: FontWeight.w700,
                fontFeatures: _tabularFigures,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          UserAvatar(
            photoUrl: entry.photoUrl,
            displayName: entry.displayName,
            size: 40,
            borderColor: entry.isCurrentUser ? colors.accent : null,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (entry.isCurrentUser) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.accentSoft,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                        child: Text(
                          'You',
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (isSquadLeader) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceSubtle,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                          border: Border.all(color: colors.divider),
                        ),
                        child: Text(
                          'Leader',
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  child: SizedBox(
                    height: 4,
                    child: LinearProgressIndicator(
                      value: progressRatio,
                      backgroundColor: colors.surfaceSubtle,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        isFirst || entry.isCurrentUser
                            ? colorScheme.primary
                            : colors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                entry.formattedFocusDuration,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: _tabularFigures,
                  color: isFirst ? colorScheme.primary : colors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${entry.tasksCompleted} ${entry.tasksCompleted == 1 ? 'task' : 'tasks'}',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  fontFeatures: _tabularFigures,
                ),
              ),
            ],
          ),
          if (canKick)
            IconButton(
              key: ValueKey('kick_member_${entry.uid}'),
              tooltip: 'Remove member',
              onPressed: onKick,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.person_remove_outlined,
                size: 18,
                color: colors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

class _CreateSquadDialog extends StatefulWidget {
  const _CreateSquadDialog({required this.onCreate});

  final Future<SquadInfo> Function(String name) onCreate;

  @override
  State<_CreateSquadDialog> createState() => _CreateSquadDialogState();
}

class _CreateSquadDialogState extends State<_CreateSquadDialog> {
  late final TextEditingController _controller;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a squad name.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _error = null;
      _submitting = true;
    });

    try {
      final created = await widget.onCreate(name);
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Create Squad'),
      content: TextField(
        key: const ValueKey('create_squad_name_field'),
        controller: _controller,
        maxLength: 32,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'Squad Name',
          hintText: 'e.g. Embed Crew',
          errorText: _error,
          counterText: '',
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm_create_squad_button'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Create'),
        ),
      ],
    );
  }
}

class _JoinSquadDialog extends StatefulWidget {
  const _JoinSquadDialog({required this.onJoin});

  final Future<SquadInfo> Function(String code) onJoin;

  @override
  State<_JoinSquadDialog> createState() => _JoinSquadDialogState();
}

class _JoinSquadDialogState extends State<_JoinSquadDialog> {
  late final TextEditingController _controller;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(
      _controller.text,
    );
    if (normalized == null) {
      setState(() => _error = 'Enter a 7-character code.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _error = null;
      _submitting = true;
    });

    try {
      final joined = await widget.onJoin(normalized);
      if (!mounted) return;
      Navigator.of(context).pop(joined);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Join Squad'),
      content: TextField(
        key: const ValueKey('join_squad_code_input'),
        controller: _controller,
        maxLength: 7,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: <TextInputFormatter>[
          _UpperCaseAlphanumericFormatter(),
        ],
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontFeatures: _tabularFigures,
          letterSpacing: 1.4,
          fontWeight: FontWeight.w700,
        ),
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: '7-character Invite Code',
          hintText: 'A7K9M2X',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm_join_squad_button'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Join'),
        ),
      ],
    );
  }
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
