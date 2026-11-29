import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'date_time_utils.dart';

/// Injectable wall-clock provider for deterministic tests and timezone-safe date logic.
final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Reactive local calendar date (`YYYY-MM-DD`) that updates on midnight rollover
/// or app resume/timezone change so Today, Tomorrow, streaks, and tasks never go stale.
class CurrentDateKeyController extends Notifier<String> {
  @override
  String build() {
    final nowFn = ref.watch(nowProvider);
    return DateTimeUtils.toLocalDateKey(nowFn());
  }

  /// Re-evaluates the local date key against [nowProvider] and updates state if
  /// the calendar day changed (e.g. across midnight or timezone change).
  void syncWithClock() {
    final nextKey = DateTimeUtils.toLocalDateKey(ref.read(nowProvider)());
    if (nextKey != state) {
      state = nextKey;
    }
  }
}

final currentDateKeyProvider =
    NotifierProvider<CurrentDateKeyController, String>(
  CurrentDateKeyController.new,
);

final todayDateKeyProvider = Provider<String>((ref) {
  return ref.watch(currentDateKeyProvider);
});

final tomorrowDateKeyProvider = Provider<String>((ref) {
  return DateTimeUtils.addCalendarDays(ref.watch(currentDateKeyProvider), 1);
});
