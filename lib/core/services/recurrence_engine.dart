import '../models/recurrence_models.dart';
import '../utils/date_time_utils.dart';

/// Pure, deterministic recurrence date expansion engine.
///
/// Generates bounded occurrence date keys (`YYYY-MM-DD`) without relying on
/// unguarded `Duration(days: ...)` arithmetic or writing duplicate dates.
class RecurrenceEngine {
  const RecurrenceEngine();

  /// Returns `true` if [date] falls on [rule]'s schedule.
  bool matchesDate({
    required RecurrenceRuleSpec rule,
    required DateTime date,
  }) {
    return matchesDateKey(
      rule: rule,
      dateKey: DateTimeUtils.toLocalDateKey(date),
    );
  }

  /// Returns `true` if local `YYYY-MM-DD` [dateKey] falls on [rule]'s schedule.
  bool matchesDateKey({
    required RecurrenceRuleSpec rule,
    required String dateKey,
  }) {
    return generateDatesInRange(
      rule: rule,
      rangeStartDate: dateKey,
      rangeEndDate: dateKey,
    ).isNotEmpty;
  }

  /// Generates sorted local calendar date keys inside `[rangeStartDate, rangeEndDate]`
  /// clipped to `[rule.startDate, rule.endDate]`.
  List<String> generateDatesInRange({
    required RecurrenceRuleSpec rule,
    required String rangeStartDate,
    required String rangeEndDate,
  }) {
    DateTimeUtils.parseLocalDateKey(rangeStartDate);
    DateTimeUtils.parseLocalDateKey(rangeEndDate);

    if (rangeEndDate.compareTo(rangeStartDate) < 0) {
      return const <String>[];
    }

    final effectiveStart = DateTimeUtils.maxDateKey(rule.startDate, rangeStartDate);
    final effectiveEnd = rule.endDate == null
        ? rangeEndDate
        : DateTimeUtils.minDateKey(rule.endDate!, rangeEndDate);

    if (effectiveEnd.compareTo(effectiveStart) < 0) {
      return const <String>[];
    }

    return switch (rule.type) {
      RecurrenceType.daily => _generateDaily(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          interval: rule.interval,
        ),
      RecurrenceType.weekdays => _generateWeekly(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          intervalWeeks: 1,
          weekdays: rule.weekdays!,
        ),
      RecurrenceType.weekly => _generateWeekly(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          intervalWeeks: rule.interval,
          weekdays: rule.weekdays ?? <int>{DateTimeUtils.isoWeekday(rule.startDate)},
        ),
      RecurrenceType.monthly => _generateMonthly(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          intervalMonths: rule.interval,
          targetDayOfMonth:
              rule.dayOfMonth ?? DateTimeUtils.parseLocalDateKey(rule.startDate).day,
        ),
      RecurrenceType.custom => _generateCustom(
          rule: rule,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
        ),
    };
  }

  List<String> _generateCustom({
    required RecurrenceRuleSpec rule,
    required String effectiveStart,
    required String effectiveEnd,
  }) {
    return switch (rule.customUnit!) {
      CustomRecurrenceUnit.days => _generateDaily(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          interval: rule.interval,
        ),
      CustomRecurrenceUnit.weeks => _generateWeekly(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          intervalWeeks: rule.interval,
          weekdays: rule.weekdays ?? <int>{DateTimeUtils.isoWeekday(rule.startDate)},
        ),
      CustomRecurrenceUnit.months => _generateMonthly(
          startDate: rule.startDate,
          effectiveStart: effectiveStart,
          effectiveEnd: effectiveEnd,
          intervalMonths: rule.interval,
          targetDayOfMonth:
              rule.dayOfMonth ?? DateTimeUtils.parseLocalDateKey(rule.startDate).day,
        ),
    };
  }

  List<String> _generateDaily({
    required String startDate,
    required String effectiveStart,
    required String effectiveEnd,
    required int interval,
  }) {
    final offsetFromRuleStart = DateTimeUtils.calendarDaysBetween(startDate, effectiveStart);
    final remainder = offsetFromRuleStart % interval;
    final firstShift = remainder == 0 ? 0 : interval - remainder;

    var cursor = DateTimeUtils.addCalendarDays(effectiveStart, firstShift);
    final results = <String>[];
    while (cursor.compareTo(effectiveEnd) <= 0) {
      results.add(cursor);
      cursor = DateTimeUtils.addCalendarDays(cursor, interval);
    }
    return results;
  }

  List<String> _generateWeekly({
    required String startDate,
    required String effectiveStart,
    required String effectiveEnd,
    required int intervalWeeks,
    required Set<int> weekdays,
  }) {
    final ruleWeekMonday = DateTimeUtils.startOfIsoWeek(startDate);
    final effectiveWeekMonday = DateTimeUtils.startOfIsoWeek(effectiveStart);
    final startWeekDiff =
        DateTimeUtils.calendarDaysBetween(ruleWeekMonday, effectiveWeekMonday) ~/ 7;
    final remainder = startWeekDiff % intervalWeeks;
    var weekIndex = remainder == 0
        ? startWeekDiff
        : startWeekDiff + (intervalWeeks - remainder);

    final sortedDays = weekdays.toList()..sort();
    final results = <String>[];

    while (true) {
      final monday = DateTimeUtils.addCalendarDays(ruleWeekMonday, weekIndex * 7);
      if (monday.compareTo(effectiveEnd) > 0) {
        break;
      }
      for (final weekday in sortedDays) {
        final candidate = DateTimeUtils.addCalendarDays(monday, weekday - 1);
        if (candidate.compareTo(effectiveStart) >= 0 &&
            candidate.compareTo(effectiveEnd) <= 0) {
          results.add(candidate);
        }
      }
      weekIndex += intervalWeeks;
    }
    return results;
  }

  List<String> _generateMonthly({
    required String startDate,
    required String effectiveStart,
    required String effectiveEnd,
    required int intervalMonths,
    required int targetDayOfMonth,
  }) {
    final startDt = DateTimeUtils.parseLocalDateKey(startDate);
    final effStartDt = DateTimeUtils.parseLocalDateKey(effectiveStart);

    final rawMonthDiff =
        (effStartDt.year - startDt.year) * 12 + (effStartDt.month - startDt.month);
    final nonNegMonthDiff = rawMonthDiff < 0 ? 0 : rawMonthDiff;
    final remainder = nonNegMonthDiff % intervalMonths;
    var monthOffset = remainder == 0
        ? nonNegMonthDiff
        : nonNegMonthDiff + (intervalMonths - remainder);

    final results = <String>[];
    while (true) {
      final candidate = DateTimeUtils.addCalendarMonths(
        startDate,
        monthOffset,
        targetDayOfMonth: targetDayOfMonth,
      );
      if (candidate.compareTo(effectiveEnd) > 0) {
        break;
      }
      if (candidate.compareTo(effectiveStart) >= 0) {
        results.add(candidate);
      }
      monthOffset += intervalMonths;
    }
    return results;
  }
}
