import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/constants/app_constants.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../../shared/widgets/task_card.dart';
import '../domain/task_models.dart';
import 'tasks_providers.dart';
import 'widgets/category_manager_sheet.dart';
import 'widgets/reschedule_sheet.dart';
import 'widgets/task_detail_sheet.dart';
import 'widgets/task_form_sheet.dart';

/// Complete Task Organizer screen with buckets, search, filters, and CRUD.
class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  late final TextEditingController _searchCtrl;

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(
      text: ref.read(taskFilterProvider).searchQuery,
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFilterDate(TaskFilterState filter) async {
    final now = ref.read(nowProvider)();
    final initial = filter.specificDate != null
        ? DateTimeUtils.parseLocalDateKey(filter.specificDate!)
        : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked != null) {
      ref
          .read(taskFilterProvider.notifier)
          .setSpecificDate(DateTimeUtils.toLocalDateKey(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(taskFilterProvider);
    final filterCtrl = ref.read(taskFilterProvider.notifier);
    final filteredAsync = ref.watch(filteredTasksProvider);
    final categories = ref.watch(categoriesProvider).value ?? const <CategoryItem>[];
    final todayKey = DateTimeUtils.toLocalDateKey(ref.watch(nowProvider)());
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final actions = ref.read(taskActionsProvider);

    Future<bool> confirmAndDelete(TaskItem item) async {
      final confirmed = await showFlowConfirmDialog(
        context,
        title: 'Delete task?',
        message:
            'Delete "${item.title}"? Completed activity history and focus records remain preserved.',
        confirmLabel: 'Delete',
        isDestructive: true,
      );
      if (confirmed) {
        await actions.deleteTask(item.taskId);
      }
      return confirmed;
    }

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'tasks_add_task_fab',
        backgroundColor: colors.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        onPressed: () => showTaskFormSheet(
          context,
          initialDueDate: filter.specificDate,
        ),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Task'),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.lg,
                AppSpacing.pageHorizontal,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('Tasks', style: textTheme.headlineLarge),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => showCategoryManagerSheet(context),
                        icon: const Icon(Icons.sell_outlined, size: 17),
                        label: const Text('Categories'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search tasks or notes...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: filter.searchQuery.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _searchCtrl.clear();
                                filterCtrl.setSearchQuery('');
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : null,
                    ),
                    onChanged: filterCtrl.setSearchQuery,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => context.push('/tasks/calendar'),
                          icon: const Icon(Icons.calendar_month_outlined, size: 17),
                          label: const Text(
                            'Calendar',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => context.push('/tasks/timeline'),
                          icon: const Icon(Icons.view_day_outlined, size: 17),
                          label: const Text(
                            'Timeline',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.pageHorizontal,
              ),
              child: Row(
                children: [
                  for (final section in TaskOrgSection.values) ...[
                    ChoiceChip(
                      label: Text(section.label),
                      selected: filter.section == section,
                      onSelected: (_) => filterCtrl.setSection(section),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                0,
                AppSpacing.pageHorizontal,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  _PriorityFilterChip(
                    selected: filter.priority,
                    onChanged: filterCtrl.setPriority,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  _CategoryFilterChip(
                    categories: categories,
                    selectedId: filter.categoryId,
                    onChanged: filterCtrl.setCategoryId,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  InputChip(
                    avatar: const Icon(
                      Icons.calendar_today_outlined,
                      size: 15,
                    ),
                    label: Text(
                      filter.specificDate == null
                          ? 'Date'
                          : DateFormat('d MMM yyyy').format(
                              DateTimeUtils.parseLocalDateKey(
                                filter.specificDate!,
                              ),
                            ),
                    ),
                    selected: filter.specificDate != null,
                    onPressed: () => _pickFilterDate(filter),
                    onDeleted: filter.specificDate == null
                        ? null
                        : () => filterCtrl.setSpecificDate(null),
                  ),
                  if (filter.hasActiveFacetFilters) ...[
                    const SizedBox(width: AppSpacing.xs),
                    TextButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        filterCtrl.clearAllFilters();
                      },
                      child: const Text('Reset'),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 1, color: colors.divider),
            Expanded(
              child: filteredAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Padding(
                  padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
                  child: FlowEmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Could not load tasks',
                    description: '$err',
                    action: FilledButton(
                      onPressed: () => ref.invalidate(allTasksProvider),
                      child: const Text('Retry'),
                    ),
                  ),
                ),
                data: (items) {
                  if (items.isEmpty) {
                    return ListView(
                      padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
                      children: [
                        const SizedBox(height: AppSpacing.lg),
                        FlowEmptyState(
                          icon: Icons.checklist_rounded,
                          title: filter.hasActiveFacetFilters
                              ? 'No matching tasks'
                              : 'No tasks in ${filter.section.label}',
                          description: filter.hasActiveFacetFilters
                              ? 'Try adjusting or resetting your filters.'
                              : 'Tap + Add Task to create a task or recurring habit.',
                          action: filter.hasActiveFacetFilters
                              ? OutlinedButton(
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    filterCtrl.clearAllFilters();
                                  },
                                  child: const Text('Clear filters'),
                                )
                              : FilledButton.icon(
                                  onPressed: () => showTaskFormSheet(context),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('Add Task'),
                                ),
                        ),
                      ],
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.pageHorizontal,
                      AppSpacing.md,
                      AppSpacing.pageHorizontal,
                      96,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.sm),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return TaskCard(
                        item: item,
                        todayKey: todayKey,
                        onToggleComplete: () => actions.toggleComplete(item),
                        onToggleInProgress: () =>
                            actions.toggleInProgress(item),
                        onSkipOccurrence: () => actions.skipOccurrence(item),
                        onTap: () => showTaskDetailSheet(context, item),
                        onReschedule: () =>
                            showRescheduleSheet(context, ref, item),
                        onDelete: () => confirmAndDelete(item),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PriorityFilterChip extends StatelessWidget {
  const _PriorityFilterChip({
    required this.selected,
    required this.onChanged,
  });

  final TaskPriority? selected;
  final ValueChanged<TaskPriority?> onChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<TaskPriority?>(
      onSelected: onChanged,
      itemBuilder: (context) => [
        const PopupMenuItem<TaskPriority?>(
          value: null,
          child: Text('All priorities'),
        ),
        for (final p in TaskPriority.values)
          PopupMenuItem<TaskPriority?>(
            value: p,
            child: Text(p.label),
          ),
      ],
      child: Chip(
        avatar: const Icon(Icons.flag_outlined, size: 15),
        label: Text(selected?.label ?? 'Priority'),
        deleteIcon: selected != null ? const Icon(Icons.close, size: 15) : null,
        onDeleted: selected != null ? () => onChanged(null) : null,
      ),
    );
  }
}

class _CategoryFilterChip extends StatelessWidget {
  const _CategoryFilterChip({
    required this.categories,
    required this.selectedId,
    required this.onChanged,
  });

  final List<CategoryItem> categories;
  final String? selectedId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final selectedCat = categories.cast<CategoryItem?>().firstWhere(
          (c) => c!.id == selectedId,
          orElse: () => null,
        );

    return PopupMenuButton<String?>(
      onSelected: onChanged,
      itemBuilder: (context) => [
        const PopupMenuItem<String?>(
          value: null,
          child: Text('All categories'),
        ),
        for (final c in categories)
          PopupMenuItem<String?>(
            value: c.id,
            child: Text(c.name),
          ),
      ],
      child: Chip(
        avatar: const Icon(Icons.label_outline_rounded, size: 15),
        label: Text(selectedCat?.name ?? 'Category'),
        deleteIcon:
            selectedId != null ? const Icon(Icons.close, size: 15) : null,
        onDeleted: selectedId != null ? () => onChanged(null) : null,
      ),
    );
  }
}
