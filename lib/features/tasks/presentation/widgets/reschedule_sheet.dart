import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/clock_provider.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../domain/task_models.dart';
import '../tasks_providers.dart';

/// Opens a quick rescheduling sheet supporting one-off tasks & recurring occurrences.
Future<void> showRescheduleSheet(
  BuildContext context,
  WidgetRef ref,
  TaskItem item,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _RescheduleSheet(item: item),
  );
}

class _RescheduleSheet extends ConsumerStatefulWidget {
  const _RescheduleSheet({required this.item});

  final TaskItem item;

  @override
  ConsumerState<_RescheduleSheet> createState() => _RescheduleSheetState();
}

class _RescheduleSheetState extends ConsumerState<_RescheduleSheet> {
  late String? _selectedDate;
  late int? _selectedTime;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.item.dueDate;
    _selectedTime = widget.item.dueTimeMinutes;
  }

  Future<void> _pickDate() async {
    final now = ref.read(nowProvider)();
    final initial = _selectedDate != null
        ? DateTimeUtils.parseLocalDateKey(_selectedDate!)
        : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = DateTimeUtils.toLocalDateKey(picked);
        _errorText = null;
      });
    }
  }

  Future<void> _pickTime() async {
    final initial = _selectedTime != null
        ? TimeOfDay(hour: _selectedTime! ~/ 60, minute: _selectedTime! % 60)
        : const TimeOfDay(hour: 9, minute: 0);
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked != null) {
      setState(() {
        _selectedTime = picked.hour * 60 + picked.minute;
      });
    }
  }

  Future<void> _save() async {
    if (widget.item.isRecurring && _selectedDate == null) {
      setState(() => _errorText = 'Recurring occurrences require a date.');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      await ref.read(taskActionsProvider).reschedule(
            widget.item,
            newDate: _selectedDate,
            newTimeMinutes: _selectedTime,
            clearTime: _selectedTime == null,
          );
      if (mounted) Navigator.of(context).pop();
    } on OccurrenceConflictException catch (e) {
      if (mounted) {
        setState(() {
          _errorText =
              'Another occurrence is already scheduled on ${e.scheduledDate}.';
          _saving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = 'Could not reschedule: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final now = ref.watch(nowProvider)();
    final todayKey = DateTimeUtils.toLocalDateKey(now);
    final tomorrowKey = DateTimeUtils.addCalendarDays(todayKey, 1);
    final nextWeekKey = DateTimeUtils.addCalendarDays(todayKey, 7);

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
            Text('Reschedule task', style: textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                ChoiceChip(
                  label: const Text('Today'),
                  selected: _selectedDate == todayKey,
                  onSelected: (_) => setState(() {
                    _selectedDate = todayKey;
                    _errorText = null;
                  }),
                ),
                ChoiceChip(
                  label: const Text('Tomorrow'),
                  selected: _selectedDate == tomorrowKey,
                  onSelected: (_) => setState(() {
                    _selectedDate = tomorrowKey;
                    _errorText = null;
                  }),
                ),
                ChoiceChip(
                  label: const Text('Next week'),
                  selected: _selectedDate == nextWeekKey,
                  onSelected: (_) => setState(() {
                    _selectedDate = nextWeekKey;
                    _errorText = null;
                  }),
                ),
                if (!widget.item.isRecurring)
                  ChoiceChip(
                    label: const Text('No date'),
                    selected: _selectedDate == null,
                    onSelected: (_) => setState(() {
                      _selectedDate = null;
                      _errorText = null;
                    }),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.calendar_month_outlined, size: 16),
                  label: Text(
                    _selectedDate == null
                        ? 'Pick date'
                        : FormatUtils.formatTaskDueLabel(
                            dueDate: _selectedDate,
                            dueTimeMinutes: null,
                            todayKey: todayKey,
                          ),
                  ),
                  onPressed: _pickDate,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.access_time_rounded, size: 18),
                    label: Text(
                      _selectedTime == null
                          ? 'All day (optional time)'
                          : FormatUtils.formatMinutesOfDay(_selectedTime!),
                    ),
                  ),
                ),
                if (_selectedTime != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  IconButton(
                    tooltip: 'Clear time',
                    onPressed: () => setState(() => _selectedTime = null),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ],
            ),
            if (_errorText != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                _errorText!,
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving...' : 'Apply schedule'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
