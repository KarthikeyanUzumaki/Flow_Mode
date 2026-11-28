import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/clock_provider.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../data/goal_repository.dart';

/// Opens a bottom sheet to configure today's focus time & optional task goal.
Future<void> showDailyGoalSheet(
  BuildContext context,
  WidgetRef ref,
  DailyGoalSummary currentGoal,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _DailyGoalSheet(currentGoal: currentGoal),
  );
}

class _DailyGoalSheet extends ConsumerStatefulWidget {
  const _DailyGoalSheet({required this.currentGoal});

  final DailyGoalSummary currentGoal;

  @override
  ConsumerState<_DailyGoalSheet> createState() => _DailyGoalSheetState();
}

class _DailyGoalSheetState extends ConsumerState<_DailyGoalSheet> {
  late int _focusMinutes;
  late int? _taskGoalCount;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _focusMinutes = widget.currentGoal.focusGoalMinutes;
    _taskGoalCount = widget.currentGoal.taskGoalCount;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final todayKey = DateTimeUtils.toLocalDateKey(ref.read(nowProvider)());
    await ref.read(goalRepositoryProvider).setDailyGoal(
          dateKey: todayKey,
          focusGoalMinutes: _focusMinutes,
          taskGoalCount: _taskGoalCount,
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.pageHorizontal,
          AppSpacing.lg,
          AppSpacing.pageHorizontal,
          AppSpacing.xl + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Daily Focus Goal', style: textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Set your target daily focus duration. Adjusting goals never alters logged productivity.',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Focus target', style: textTheme.labelLarge),
                Text(
                  FormatUtils.formatGoalMinutes(_focusMinutes),
                  style: textTheme.titleMedium,
                ),
              ],
            ),
            Slider(
              value: _focusMinutes.toDouble().clamp(30, 480),
              min: 30,
              max: 480,
              divisions: 15,
              onChanged: (v) => setState(() => _focusMinutes = v.round()),
            ),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final preset in const <int>[60, 120, 180, 240])
                  ChoiceChip(
                    label: Text(FormatUtils.formatGoalMinutes(preset)),
                    selected: _focusMinutes == preset,
                    onSelected: (_) => setState(() => _focusMinutes = preset),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Daily task goal (optional)', style: textTheme.labelLarge),
                Switch(
                  value: _taskGoalCount != null,
                  onChanged: (enabled) => setState(
                    () => _taskGoalCount = enabled ? 5 : null,
                  ),
                ),
              ],
            ),
            if (_taskGoalCount != null)
              Row(
                children: [
                  IconButton(
                    onPressed: _taskGoalCount! > 1
                        ? () => setState(() => _taskGoalCount = _taskGoalCount! - 1)
                        : null,
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                  ),
                  Text(
                    '$_taskGoalCount tasks / day',
                    style: textTheme.bodyLarge,
                  ),
                  IconButton(
                    onPressed: () =>
                        setState(() => _taskGoalCount = _taskGoalCount! + 1),
                    icon: const Icon(Icons.add_circle_outline_rounded),
                  ),
                ],
              ),
            const SizedBox(height: AppSpacing.xl),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving...' : 'Save daily goal'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
