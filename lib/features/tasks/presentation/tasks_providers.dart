import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/services/reminder_sync_coordinator.dart';
import '../../../core/services/scoreboard_sync_service.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../data/category_repository.dart';
import '../data/task_repository.dart';
import '../domain/task_models.dart';

enum TaskOrgSection {
  allOpen('All Open'),
  today('Today'),
  tomorrow('Tomorrow'),
  upcoming('Upcoming'),
  pending('Pending'),
  completed('Completed');

  const TaskOrgSection(this.label);
  final String label;
}

@immutable
class TaskFilterState {
  const TaskFilterState({
    this.section = TaskOrgSection.allOpen,
    this.priority,
    this.categoryId,
    this.specificDate,
    this.searchQuery = '',
  });

  final TaskOrgSection section;
  final TaskPriority? priority;
  final String? categoryId;
  final String? specificDate;
  final String searchQuery;

  bool get hasActiveFacetFilters =>
      priority != null ||
      categoryId != null ||
      specificDate != null ||
      searchQuery.trim().isNotEmpty;

  TaskFilterState copyWith({
    TaskOrgSection? section,
    TaskPriority? priority,
    bool clearPriority = false,
    String? categoryId,
    bool clearCategory = false,
    String? specificDate,
    bool clearSpecificDate = false,
    String? searchQuery,
  }) {
    return TaskFilterState(
      section: section ?? this.section,
      priority: clearPriority ? null : (priority ?? this.priority),
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      specificDate:
          clearSpecificDate ? null : (specificDate ?? this.specificDate),
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }
}

class TaskFilterController extends Notifier<TaskFilterState> {
  @override
  TaskFilterState build() => const TaskFilterState();

  void setSection(TaskOrgSection section) {
    state = state.copyWith(section: section);
  }

  void setPriority(TaskPriority? priority) {
    state = state.copyWith(
      priority: priority,
      clearPriority: priority == null,
    );
  }

  void setCategoryId(String? categoryId) {
    state = state.copyWith(
      categoryId: categoryId,
      clearCategory: categoryId == null,
    );
  }

  void setSpecificDate(String? dateKey) {
    state = state.copyWith(
      specificDate: dateKey,
      clearSpecificDate: dateKey == null,
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void clearAllFilters() {
    state = TaskFilterState(section: state.section);
  }
}

final taskFilterProvider =
    NotifierProvider<TaskFilterController, TaskFilterState>(
  TaskFilterController.new,
);

final categoriesProvider = StreamProvider<List<CategoryItem>>((ref) {
  return ref.watch(categoryRepositoryProvider).watchCategories();
});

final allTasksProvider = StreamProvider<List<TaskItem>>((ref) async* {
  ref.watch(currentDateKeyProvider);
  var disposed = false;
  ref.onDispose(() => disposed = true);
  final repo = ref.watch(taskRepositoryProvider);
  try {
    await repo.ensureRollingHorizon();
    if (disposed) return;
    yield* repo.watchAllTaskItems();
  } catch (e) {
    if (disposed) return;
    rethrow;
  }
});

final filteredTasksProvider = Provider<AsyncValue<List<TaskItem>>>((ref) {
  final tasksAsync = ref.watch(allTasksProvider);
  final filter = ref.watch(taskFilterProvider);
  final todayKey = ref.watch(todayDateKeyProvider);
  final allOpenMaxKey = DateTimeUtils.addCalendarDays(todayKey, 13);
  final upcomingMaxKey = DateTimeUtils.addCalendarDays(todayKey, 14);

  return tasksAsync.whenData((items) {
    final queryLower = filter.searchQuery.trim().toLowerCase();

    var matches = items.where((item) {
      if (item.isSkipped) return false;
      if (!item.isRecurring && item.oneOffStatus == TaskStatus.archived) {
        return false;
      }

      final bucket = item.bucketOn(todayKey);
      final matchesSection = switch (filter.section) {
        TaskOrgSection.allOpen => item.isOpen,
        TaskOrgSection.today => bucket == TaskBucket.today,
        TaskOrgSection.tomorrow => bucket == TaskBucket.tomorrow,
        TaskOrgSection.upcoming =>
          bucket == TaskBucket.upcoming || bucket == TaskBucket.unscheduled,
        TaskOrgSection.pending => bucket == TaskBucket.pending,
        TaskOrgSection.completed => item.isCompleted,
      };
      if (!matchesSection) return false;

      // Keep recurring projections bounded to the 14-day rolling horizon in
      // list views.
      if (filter.specificDate == null &&
          item.isRecurring &&
          item.dueDate != null) {
        if (filter.section == TaskOrgSection.allOpen &&
            item.dueDate!.compareTo(allOpenMaxKey) > 0) {
          return false;
        }
        if (filter.section == TaskOrgSection.upcoming &&
            item.dueDate!.compareTo(upcomingMaxKey) > 0) {
          return false;
        }
      }

      if (filter.priority != null && item.priority != filter.priority) {
        return false;
      }
      if (filter.categoryId != null && item.category?.id != filter.categoryId) {
        return false;
      }
      if (filter.specificDate != null && item.dueDate != filter.specificDate) {
        return false;
      }
      if (queryLower.isNotEmpty) {
        final inTitle = item.title.toLowerCase().contains(queryLower);
        final inDesc = item.description.toLowerCase().contains(queryLower);
        final inCat =
            item.category?.name.toLowerCase().contains(queryLower) ?? false;
        if (!inTitle && !inDesc && !inCat) return false;
      }
      return true;
    }).toList();

    // Deduplicate recurring tasks in open list views so each recurring master
    // task shows at most ONE next upcoming occurrence (never a multi-day log).
    if (filter.specificDate == null &&
        (filter.section == TaskOrgSection.allOpen ||
            filter.section == TaskOrgSection.upcoming ||
            filter.section == TaskOrgSection.today ||
            filter.section == TaskOrgSection.tomorrow)) {
      final earliestByTaskId = <String, TaskItem>{};
      final deduped = <TaskItem>[];
      for (final item in matches) {
        if (!item.isRecurring) {
          deduped.add(item);
          continue;
        }
        final existing = earliestByTaskId[item.taskId];
        if (existing == null) {
          earliestByTaskId[item.taskId] = item;
        } else {
          final existingDate = existing.dueDate ?? '9999-12-31';
          final candidateDate = item.dueDate ?? '9999-12-31';
          if (candidateDate.compareTo(existingDate) < 0) {
            earliestByTaskId[item.taskId] = item;
          }
        }
      }
      deduped.addAll(earliestByTaskId.values);
      matches = deduped;
    }

    matches.sort((a, b) => compareTasksForDisplay(a, b, filter.section));
    return matches;
  });
});

int compareTasksForDisplay(TaskItem a, TaskItem b, TaskOrgSection section) {
  if (section == TaskOrgSection.completed) {
    return (b.completedAtMs ?? 0).compareTo(a.completedAtMs ?? 0);
  }
  final dateA = a.dueDate ?? '9999-12-31';
  final dateB = b.dueDate ?? '9999-12-31';
  final dateCmp = dateA.compareTo(dateB);
  if (dateCmp != 0) return dateCmp;

  final timeA = a.dueTimeMinutes ?? 9999;
  final timeB = b.dueTimeMinutes ?? 9999;
  final timeCmp = timeA.compareTo(timeB);
  if (timeCmp != 0) return timeCmp;

  final priorityCmp = a.priority.index.compareTo(b.priority.index);
  if (priorityCmp != 0) return priorityCmp;

  return b.createdAtMs.compareTo(a.createdAtMs);
}

/// Facade for mutating tasks and occurrences from UI widgets.
class TaskActions {
  TaskActions(
    this._repo, {
    this.onMetricsChanged,
    this.onRemindersChanged,
  });

  final TaskRepository _repo;
  final Future<void> Function()? onMetricsChanged;
  final Future<void> Function()? onRemindersChanged;

  Future<void> toggleComplete(TaskItem item) async {
    if (item.isRecurring) {
      final occId = item.occurrenceId;
      if (occId == null) return;
      if (item.isCompleted) {
        await _repo.reopenOccurrence(occId);
      } else {
        await _repo.completeOccurrence(occId);
      }
    } else {
      if (item.isCompleted) {
        await _repo.setOneOffTaskStatus(item.taskId, TaskStatus.todo);
      } else {
        await _repo.completeOneOffTask(item.taskId);
      }
    }
    if (onRemindersChanged != null) {
      unawaited(onRemindersChanged!());
    }
    if (onMetricsChanged != null) {
      unawaited(onMetricsChanged!());
    }
  }

  Future<void> toggleInProgress(TaskItem item) async {
    if (item.isRecurring) {
      final occId = item.occurrenceId;
      if (occId == null) return;
      await _repo.reopenOccurrence(
        occId,
        targetStatus: item.isInProgress
            ? OccurrenceStatus.pending
            : OccurrenceStatus.inProgress,
      );
    } else {
      await _repo.setOneOffTaskStatus(
        item.taskId,
        item.isInProgress ? TaskStatus.todo : TaskStatus.inProgress,
      );
    }
  }

  Future<void> skipOccurrence(TaskItem item) async {
    final occId = item.occurrenceId;
    if (!item.isRecurring || occId == null) return;
    await _repo.skipOccurrence(occId);
  }

  Future<void> reschedule(
    TaskItem item, {
    required String? newDate,
    int? newTimeMinutes,
    bool clearTime = false,
  }) async {
    if (item.isRecurring) {
      final occId = item.occurrenceId;
      if (occId == null || newDate == null) return;
      await _repo.rescheduleOccurrence(
        occId,
        newDate: newDate,
        newTimeMinutes: newTimeMinutes,
        clearTime: clearTime,
      );
    } else {
      await _repo.rescheduleOneOffTask(
        item.taskId,
        newDueDate: newDate,
        newDueTimeMinutes: newTimeMinutes,
        clearTime: clearTime,
      );
    }
  }

  Future<void> stopFutureRecurrence(String taskId) {
    return _repo.stopFutureRecurrence(taskId);
  }

  Future<void> deleteTask(String taskId) async {
    await _repo.deleteTask(taskId);
    if (onRemindersChanged != null) {
      unawaited(onRemindersChanged!());
    }
    if (onMetricsChanged != null) {
      unawaited(onMetricsChanged!());
    }
  }
}

final taskActionsProvider = Provider<TaskActions>((ref) {
  return TaskActions(
    ref.watch(taskRepositoryProvider),
    onMetricsChanged: () =>
        ref.read(scoreboardSyncServiceProvider).syncStatsToAllJoinedSquads(),
    onRemindersChanged: () =>
        ref.read(reminderSyncCoordinatorProvider).syncNow(),
  );
});
