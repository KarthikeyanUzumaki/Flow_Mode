import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/constants/app_constants.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/models/recurrence_models.dart';
import '../../../../core/services/notification_service.dart';
import '../../../../core/utils/clock_provider.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../data/task_repository.dart';
import '../../domain/task_models.dart';
import '../tasks_providers.dart';
import 'category_manager_sheet.dart';
import 'json_task_import_sheet.dart';

/// Opens a unified bottom sheet to create or edit a task without page hops.
Future<void> showTaskFormSheet(
  BuildContext context, {
  TaskItem? existing,
  String? initialDueDate,
  int? initialDueTimeMinutes,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TaskFormSheet(
      existing: existing,
      initialDueDate: initialDueDate,
      initialDueTimeMinutes: initialDueTimeMinutes,
    ),
  );
}

enum _RepeatChoice {
  none('Does not repeat'),
  daily('Every day'),
  weekdays('Selected weekdays'),
  weekly('Every week'),
  monthly('Every month'),
  custom('Custom');

  const _RepeatChoice(this.label);
  final String label;
}

class _TaskFormSheet extends ConsumerStatefulWidget {
  const _TaskFormSheet({
    this.existing,
    this.initialDueDate,
    this.initialDueTimeMinutes,
  });

  final TaskItem? existing;
  final String? initialDueDate;
  final int? initialDueTimeMinutes;

  @override
  ConsumerState<_TaskFormSheet> createState() => _TaskFormSheetState();
}

class _TaskFormSheetState extends ConsumerState<_TaskFormSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _descCtrl;

  late TaskPriority _priority;
  String? _categoryId;
  String? _dueDate;
  int? _dueTimeMinutes;
  int? _estimatedMinutes;
  int? _reminderOffsetMinutes;
  bool _notificationsBlockedHint = false;
  bool _promptedNotificationPermission = false;

  late _RepeatChoice _repeatChoice;
  int _interval = 1;
  CustomRecurrenceUnit _customUnit = CustomRecurrenceUnit.days;
  late Set<int> _selectedWeekdays;
  String? _recurrenceEndDate;

  String? _titleError;
  String? _formError;
  bool _saving = false;

  bool get _isEditing => widget.existing != null;
  bool get _isEditingRecurring => widget.existing?.isRecurring ?? false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final todayKey = DateTimeUtils.toLocalDateKey(ref.read(nowProvider)());

    _titleCtrl = TextEditingController(text: existing?.title ?? '');
    _descCtrl = TextEditingController(text: existing?.description ?? '');
    _priority = existing?.priority ?? TaskPriority.medium;
    _categoryId = existing?.category?.id;
    _dueDate = existing != null
        ? (existing.isRecurring
            ? (existing.recurrenceRule?.startDate ?? existing.dueDate ?? todayKey)
            : existing.dueDate)
        : (widget.initialDueDate ?? todayKey);
    _dueTimeMinutes = existing?.dueTimeMinutes ?? widget.initialDueTimeMinutes;
    _estimatedMinutes = existing?.estimatedMinutes;
    _reminderOffsetMinutes = existing?.reminderOffsetMinutes;

    final rule = existing?.recurrenceRule;
    if (rule == null) {
      _repeatChoice = _RepeatChoice.none;
      final anchorWeekday = DateTimeUtils.isoWeekday(_dueDate ?? todayKey);
      _selectedWeekdays = <int>{anchorWeekday};
    } else {
      _repeatChoice = switch (rule.type) {
        RecurrenceType.daily => _RepeatChoice.daily,
        RecurrenceType.weekdays => _RepeatChoice.weekdays,
        RecurrenceType.weekly => _RepeatChoice.weekly,
        RecurrenceType.monthly => _RepeatChoice.monthly,
        RecurrenceType.custom => _RepeatChoice.custom,
      };
      _interval = rule.interval;
      _customUnit = rule.customUnit ?? CustomRecurrenceUnit.days;
      _selectedWeekdays = Set<int>.from(
        rule.weekdays ?? <int>{DateTimeUtils.isoWeekday(rule.startDate)},
      );
      _recurrenceEndDate = rule.endDate;
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDueDate() async {
    final now = ref.read(nowProvider)();
    final initial = _dueDate != null
        ? DateTimeUtils.parseLocalDateKey(_dueDate!)
        : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null) {
      setState(() {
        _dueDate = DateTimeUtils.toLocalDateKey(picked);
        _formError = null;
      });
    }
  }

  Future<void> _pickEndDate() async {
    final todayKey = DateTimeUtils.toLocalDateKey(ref.read(nowProvider)());
    final anchorKey = _dueDate ?? todayKey;
    final initial = _recurrenceEndDate != null
        ? DateTimeUtils.parseLocalDateKey(_recurrenceEndDate!)
        : DateTimeUtils.parseLocalDateKey(
            DateTimeUtils.addCalendarMonths(anchorKey, 1),
          );
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTimeUtils.parseLocalDateKey(anchorKey),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null) {
      setState(() {
        _recurrenceEndDate = DateTimeUtils.toLocalDateKey(picked);
        _formError = null;
      });
    }
  }

  Future<void> _pickTime() async {
    final initial = _dueTimeMinutes != null
        ? TimeOfDay(
            hour: _dueTimeMinutes! ~/ 60,
            minute: _dueTimeMinutes! % 60,
          )
        : const TimeOfDay(hour: 9, minute: 0);
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked != null) {
      setState(() => _dueTimeMinutes = picked.hour * 60 + picked.minute);
    }
  }

  RecurrenceRuleSpec _buildRuleSpec(String startDate) {
    final effectiveWeekdays = _selectedWeekdays.isEmpty
        ? <int>{DateTimeUtils.isoWeekday(startDate)}
        : _selectedWeekdays;

    return switch (_repeatChoice) {
      _RepeatChoice.none => throw StateError('Cannot build rule for none'),
      _RepeatChoice.daily => RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: startDate,
          endDate: _recurrenceEndDate,
          interval: _interval,
        ),
      _RepeatChoice.weekdays => RecurrenceRuleSpec(
          type: RecurrenceType.weekdays,
          startDate: startDate,
          endDate: _recurrenceEndDate,
          weekdays: effectiveWeekdays,
        ),
      _RepeatChoice.weekly => RecurrenceRuleSpec(
          type: RecurrenceType.weekly,
          startDate: startDate,
          endDate: _recurrenceEndDate,
          interval: _interval,
          weekdays: effectiveWeekdays,
        ),
      _RepeatChoice.monthly => RecurrenceRuleSpec(
          type: RecurrenceType.monthly,
          startDate: startDate,
          endDate: _recurrenceEndDate,
          interval: _interval,
          dayOfMonth: DateTimeUtils.parseLocalDateKey(startDate).day,
        ),
      _RepeatChoice.custom => RecurrenceRuleSpec(
          type: RecurrenceType.custom,
          startDate: startDate,
          endDate: _recurrenceEndDate,
          interval: _interval,
          customUnit: _customUnit,
          weekdays: _customUnit == CustomRecurrenceUnit.weeks
              ? effectiveWeekdays
              : null,
          dayOfMonth: _customUnit == CustomRecurrenceUnit.months
              ? DateTimeUtils.parseLocalDateKey(startDate).day
              : null,
        ),
    };
  }

  bool _ruleChanged(RecurrenceRuleSpec? oldRule, RecurrenceRuleSpec newRule) {
    if (oldRule == null) return true;
    return oldRule.type != newRule.type ||
        oldRule.startDate != newRule.startDate ||
        oldRule.endDate != newRule.endDate ||
        oldRule.interval != newRule.interval ||
        oldRule.customUnit != newRule.customUnit ||
        oldRule.dayOfMonth != newRule.dayOfMonth ||
        oldRule.toConfigurationJson() != newRule.toConfigurationJson();
  }

  Future<void> _submit() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = 'Please enter a task title.');
      return;
    }

    final todayKey = DateTimeUtils.toLocalDateKey(ref.read(nowProvider)());

    if (_repeatChoice != _RepeatChoice.none &&
        (_repeatChoice == _RepeatChoice.weekdays) &&
        _selectedWeekdays.isEmpty) {
      setState(() => _formError = 'Select at least one weekday.');
      return;
    }

    if (_repeatChoice != _RepeatChoice.none && _dueDate == null) {
      setState(() => _dueDate = todayKey);
    }

    if (_recurrenceEndDate != null &&
        _dueDate != null &&
        _recurrenceEndDate!.compareTo(_dueDate!) < 0) {
      setState(() => _formError = 'End date must be on or after start date.');
      return;
    }

    setState(() {
      _saving = true;
      _titleError = null;
      _formError = null;
    });

    final repo = ref.read(taskRepositoryProvider);

    try {
      if (_reminderOffsetMinutes != null && !_promptedNotificationPermission) {
        _promptedNotificationPermission = true;
        final granted = await ref
            .read(notificationServiceProvider)
            .ensureNotificationPermission();
        if (!granted && mounted) {
          setState(() => _notificationsBlockedHint = true);
        }
      }

      if (!_isEditing) {
        if (_repeatChoice == _RepeatChoice.none) {
          await repo.createOneOffTask(
            title: title,
            description: _descCtrl.text.trim(),
            dueDate: _dueDate,
            dueTimeMinutes: _dueTimeMinutes,
            estimatedMinutes: _estimatedMinutes,
            priority: _priority,
            categoryId: _categoryId,
            reminderOffsetMinutes: _reminderOffsetMinutes,
          );
        } else {
          final startDate = _dueDate ?? todayKey;
          await repo.createRecurringTask(
            title: title,
            description: _descCtrl.text.trim(),
            dueTimeMinutes: _dueTimeMinutes,
            estimatedMinutes: _estimatedMinutes,
            priority: _priority,
            categoryId: _categoryId,
            reminderOffsetMinutes: _reminderOffsetMinutes,
            recurrenceRule: _buildRuleSpec(startDate),
          );
        }
      } else {
        final existing = widget.existing!;
        await repo.updateTask(
          taskId: existing.taskId,
          title: title,
          description: _descCtrl.text.trim(),
          dueDate: existing.isRecurring ? null : _dueDate,
          clearDueDate: !existing.isRecurring && _dueDate == null,
          dueTimeMinutes: _dueTimeMinutes,
          clearDueTime: _dueTimeMinutes == null,
          estimatedMinutes: _estimatedMinutes,
          clearEstimatedMinutes: _estimatedMinutes == null,
          priority: _priority,
          categoryId: _categoryId,
          clearCategory: _categoryId == null,
          reminderOffsetMinutes: _reminderOffsetMinutes,
          clearReminder: _reminderOffsetMinutes == null,
        );

        if (existing.isRecurring && _repeatChoice != _RepeatChoice.none) {
          final newRule = _buildRuleSpec(
            _dueDate ?? existing.recurrenceRule?.startDate ?? todayKey,
          );
          if (_ruleChanged(existing.recurrenceRule, newRule)) {
            await repo.updateRecurrenceRule(existing.taskId, newRule);
          }
        }
      }

      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _formError = 'Could not save task: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final categoriesAsync = ref.watch(categoriesProvider);
    final todayKey = DateTimeUtils.toLocalDateKey(ref.watch(nowProvider)());
    final tomorrowKey = DateTimeUtils.addCalendarDays(todayKey, 1);

    final repeatChoices = _isEditingRecurring
        ? _RepeatChoice.values
            .where((c) => c != _RepeatChoice.none)
            .toList()
        : (_isEditing
            ? const <_RepeatChoice>[_RepeatChoice.none]
            : _RepeatChoice.values);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      minChildSize: 0.55,
      maxChildSize: 0.96,
      builder: (context, scrollController) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _isEditing ? 'Edit task' : 'New task',
                      style: textTheme.titleLarge,
                    ),
                  ),
                  if (!_isEditing) ...[
                    TextButton.icon(
                      key: const ValueKey('task_form_import_json_button'),
                      onPressed: () {
                        final rootNavigator = Navigator.of(context);
                        rootNavigator.pop();
                        showJsonTaskImportSheet(rootNavigator.context);
                      },
                      icon: const Icon(Icons.data_object_rounded, size: 17),
                      label: const Text('Import JSON'),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.divider),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.pageHorizontal,
                  AppSpacing.lg,
                  AppSpacing.pageHorizontal,
                  AppSpacing.xl,
                ),
                children: [
                  TextField(
                    controller: _titleCtrl,
                    autofocus: !_isEditing,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: 'Title',
                      hintText: 'What needs to be done?',
                      errorText: _titleError,
                    ),
                    onChanged: (_) {
                      if (_titleError != null) {
                        setState(() => _titleError = null);
                      }
                    },
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: _descCtrl,
                    minLines: 2,
                    maxLines: 4,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                      hintText: 'Notes, links, or checklist details',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text('Priority', style: textTheme.labelLarge),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    children: [
                      for (final p in TaskPriority.values)
                        ChoiceChip(
                          label: Text(p.label),
                          selected: _priority == p,
                          onSelected: (_) => setState(() => _priority = p),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Category', style: textTheme.labelLarge),
                      TextButton.icon(
                        onPressed: () async {
                          final created = await showQuickCreateCategoryDialog(
                            context,
                            ref,
                          );
                          if (created != null && mounted) {
                            setState(() => _categoryId = created.id);
                          }
                        },
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('New'),
                      ),
                    ],
                  ),
                  categoriesAsync.when(
                    loading: () => const LinearProgressIndicator(),
                    error: (err, _) => Text('Failed to load categories: $err'),
                    data: (cats) => Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      children: [
                        ChoiceChip(
                          label: const Text('None'),
                          selected: _categoryId == null,
                          onSelected: (_) => setState(() => _categoryId = null),
                        ),
                        for (final cat in cats)
                          ChoiceChip(
                            avatar: Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: Color(cat.colour),
                                shape: BoxShape.circle,
                              ),
                            ),
                            label: Text(cat.name),
                            selected: _categoryId == cat.id,
                            onSelected: (_) =>
                                setState(() => _categoryId = cat.id),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    _repeatChoice == _RepeatChoice.none
                        ? 'Due date'
                        : 'Starts on',
                    style: textTheme.labelLarge,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [
                      ChoiceChip(
                        label: const Text('Today'),
                        selected: _dueDate == todayKey,
                        onSelected: (_) => setState(() => _dueDate = todayKey),
                      ),
                      ChoiceChip(
                        label: const Text('Tomorrow'),
                        selected: _dueDate == tomorrowKey,
                        onSelected: (_) =>
                            setState(() => _dueDate = tomorrowKey),
                      ),
                      if (_repeatChoice == _RepeatChoice.none)
                        ChoiceChip(
                          label: const Text('No date'),
                          selected: _dueDate == null,
                          onSelected: (_) => setState(() => _dueDate = null),
                        ),
                      ActionChip(
                        avatar: const Icon(
                          Icons.calendar_month_outlined,
                          size: 16,
                        ),
                        label: Text(
                          _dueDate == null
                              ? 'Pick date'
                              : DateFormat('d MMM yyyy').format(
                                  DateTimeUtils.parseLocalDateKey(_dueDate!),
                                ),
                        ),
                        onPressed: _pickDueDate,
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
                            _dueTimeMinutes == null
                                ? 'All day (tap to set time)'
                                : FormatUtils.formatMinutesOfDay(
                                    _dueTimeMinutes!,
                                  ),
                          ),
                        ),
                      ),
                      if (_dueTimeMinutes != null) ...[
                        const SizedBox(width: AppSpacing.sm),
                        IconButton(
                          tooltip: 'Clear time',
                          onPressed: () =>
                              setState(() => _dueTimeMinutes = null),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text('Duration', style: textTheme.labelLarge),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final entry in const <(int?, String)>[
                        (null, 'None'),
                        (15, '15m'),
                        (30, '30m'),
                        (45, '45m'),
                        (60, '1h'),
                        (120, '2h'),
                      ])
                        ChoiceChip(
                          label: Text(entry.$2),
                          selected: _estimatedMinutes == entry.$1,
                          onSelected: (_) =>
                              setState(() => _estimatedMinutes = entry.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text('Reminder', style: textTheme.labelLarge),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final entry in const <(int?, String)>[
                        (null, 'None'),
                        (0, 'At due time'),
                        (10, '10m before'),
                        (30, '30m before'),
                        (60, '1h before'),
                      ])
                        ChoiceChip(
                          label: Text(entry.$2),
                          selected: _reminderOffsetMinutes == entry.$1,
                          onSelected: (_) async {
                            setState(() => _reminderOffsetMinutes = entry.$1);
                            if (entry.$1 != null) {
                              _promptedNotificationPermission = true;
                              final granted = await ref
                                  .read(notificationServiceProvider)
                                  .ensureNotificationPermission();
                              if (mounted) {
                                setState(
                                  () => _notificationsBlockedHint = !granted,
                                );
                              }
                            } else {
                              setState(() => _notificationsBlockedHint = false);
                            }
                          },
                        ),
                    ],
                  ),
                  if (_notificationsBlockedHint &&
                      _reminderOffsetMinutes != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.surfaceSubtle,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(color: colors.divider),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.notifications_off_outlined,
                            size: 16,
                            color: colors.warning,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              'Notifications are blocked in system settings. Task will still save.',
                              style: textTheme.bodySmall,
                            ),
                          ),
                          TextButton(
                            onPressed: () => ref
                                .read(notificationServiceProvider)
                                .openSystemNotificationSettings(),
                            child: const Text('Settings'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (repeatChoices.length > 1 || _isEditingRecurring) ...[
                    const SizedBox(height: AppSpacing.xl),
                    Text('Repeat', style: textTheme.labelLarge),
                    if (_isEditingRecurring) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        'Changes update future pending occurrences while keeping past completions intact.',
                        style: textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      children: [
                        for (final choice in repeatChoices)
                          ChoiceChip(
                            label: Text(choice.label),
                            selected: _repeatChoice == choice,
                            onSelected: (_) => setState(() {
                              _repeatChoice = choice;
                              _formError = null;
                            }),
                          ),
                      ],
                    ),
                    if (_repeatChoice != _RepeatChoice.none) ...[
                      const SizedBox(height: AppSpacing.md),
                      _RecurrenceOptionsPanel(
                        choice: _repeatChoice,
                        interval: _interval,
                        customUnit: _customUnit,
                        selectedWeekdays: _selectedWeekdays,
                        endDate: _recurrenceEndDate,
                        onIntervalChanged: (val) =>
                            setState(() => _interval = val),
                        onCustomUnitChanged: (unit) =>
                            setState(() => _customUnit = unit),
                        onToggleWeekday: (day) {
                          setState(() {
                            if (_selectedWeekdays.contains(day)) {
                              if (_selectedWeekdays.length > 1) {
                                _selectedWeekdays.remove(day);
                              }
                            } else {
                              _selectedWeekdays.add(day);
                            }
                          });
                        },
                        onPickEndDate: _pickEndDate,
                        onClearEndDate: () =>
                            setState(() => _recurrenceEndDate = null),
                      ),
                    ],
                  ],
                  if (_formError != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      _formError!,
                      style: textTheme.bodySmall?.copyWith(color: colors.danger),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: colors.divider),
            Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.md,
                AppSpacing.pageHorizontal,
                AppSpacing.md + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saving ? null : _submit,
                  child: Text(
                    _saving
                        ? 'Saving...'
                        : (_isEditing ? 'Save changes' : 'Create task'),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RecurrenceOptionsPanel extends StatelessWidget {
  const _RecurrenceOptionsPanel({
    required this.choice,
    required this.interval,
    required this.customUnit,
    required this.selectedWeekdays,
    required this.endDate,
    required this.onIntervalChanged,
    required this.onCustomUnitChanged,
    required this.onToggleWeekday,
    required this.onPickEndDate,
    required this.onClearEndDate,
  });

  final _RepeatChoice choice;
  final int interval;
  final CustomRecurrenceUnit customUnit;
  final Set<int> selectedWeekdays;
  final String? endDate;
  final ValueChanged<int> onIntervalChanged;
  final ValueChanged<CustomRecurrenceUnit> onCustomUnitChanged;
  final ValueChanged<int> onToggleWeekday;
  final VoidCallback onPickEndDate;
  final VoidCallback onClearEndDate;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    const weekdays = <(int, String)>[
      (DateTime.monday, 'M'),
      (DateTime.tuesday, 'T'),
      (DateTime.wednesday, 'W'),
      (DateTime.thursday, 'T'),
      (DateTime.friday, 'F'),
      (DateTime.saturday, 'S'),
      (DateTime.sunday, 'S'),
    ];

    final showInterval = choice != _RepeatChoice.weekdays;
    final showWeekdays = choice == _RepeatChoice.weekdays ||
        choice == _RepeatChoice.weekly ||
        (choice == _RepeatChoice.custom &&
            customUnit == CustomRecurrenceUnit.weeks);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showInterval)
            Row(
              children: [
                Text('Every', style: textTheme.bodyMedium),
                const SizedBox(width: AppSpacing.sm),
                IconButton(
                  tooltip: 'Decrease interval',
                  onPressed:
                      interval > 1 ? () => onIntervalChanged(interval - 1) : null,
                  icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                ),
                Text('$interval', style: textTheme.titleMedium),
                IconButton(
                  tooltip: 'Increase interval',
                  onPressed: () => onIntervalChanged(interval + 1),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                ),
                if (choice == _RepeatChoice.custom) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: DropdownButton<CustomRecurrenceUnit>(
                      isExpanded: true,
                      value: customUnit,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final unit in CustomRecurrenceUnit.values)
                          DropdownMenuItem(
                            value: unit,
                            child: Text(unit.dbValue),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) onCustomUnitChanged(v);
                      },
                    ),
                  ),
                ] else
                  Text(
                    switch (choice) {
                      _RepeatChoice.daily => interval == 1 ? 'day' : 'days',
                      _RepeatChoice.weekly => interval == 1 ? 'week' : 'weeks',
                      _RepeatChoice.monthly =>
                        interval == 1 ? 'month' : 'months',
                      _ => '',
                    },
                    style: textTheme.bodyMedium,
                  ),
              ],
            ),
          if (showWeekdays) ...[
            if (showInterval) const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final wd in weekdays)
                  FilterChip(
                    label: Text(wd.$2),
                    selected: selectedWeekdays.contains(wd.$1),
                    onSelected: (_) => onToggleWeekday(wd.$1),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: onPickEndDate,
                  icon: const Icon(Icons.event_available_outlined, size: 16),
                  label: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      endDate == null
                          ? 'No end date (tap to set)'
                          : 'Ends ${DateFormat('d MMM yyyy').format(DateTimeUtils.parseLocalDateKey(endDate!))}',
                    ),
                  ),
                ),
              ),
              if (endDate != null)
                IconButton(
                  tooltip: 'Clear end date',
                  onPressed: onClearEndDate,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
