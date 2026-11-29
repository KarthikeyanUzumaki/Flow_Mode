import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../tasks/data/task_repository.dart';
import '../../tasks/domain/task_models.dart';

/// Calendar and timeline data facade backed directly by `TaskRepository` and Drift.
class CalendarRepository {
  CalendarRepository(this._taskRepository);

  final TaskRepository _taskRepository;

  Stream<List<TaskItem>> watchAllCalendarItems() {
    return _taskRepository.watchAllTaskItems();
  }

  Stream<List<TaskItem>> watchCalendarItemsForRange({
    required String rangeStartDate,
    required String rangeEndDate,
  }) {
    return _taskRepository.watchTaskItemsInRange(
      rangeStartDate: rangeStartDate,
      rangeEndDate: rangeEndDate,
    );
  }

  Future<void> ensureRangeExpanded({
    required String startDateKey,
    required String endDateKey,
  }) async {
    await _taskRepository.ensureRollingHorizon();
    await _taskRepository.ensureOccurrencesForRange(
      rangeStartDate: startDateKey,
      rangeEndDate: endDateKey,
    );
  }
}

final calendarRepositoryProvider = Provider<CalendarRepository>((ref) {
  return CalendarRepository(ref.watch(taskRepositoryProvider));
});
