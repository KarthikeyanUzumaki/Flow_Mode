import 'dart:convert';

import '../utils/date_time_utils.dart';

enum RecurrenceType {
  daily('daily'),
  weekdays('weekdays'),
  weekly('weekly'),
  monthly('monthly'),
  custom('custom');

  const RecurrenceType(this.dbValue);
  final String dbValue;

  static RecurrenceType fromDb(String value) {
    return RecurrenceType.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError.value(value, 'recurrenceType'),
    );
  }
}

enum CustomRecurrenceUnit {
  days('days'),
  weeks('weeks'),
  months('months');

  const CustomRecurrenceUnit(this.dbValue);
  final String dbValue;

  static CustomRecurrenceUnit fromDb(String value) {
    return CustomRecurrenceUnit.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError.value(value, 'customUnit'),
    );
  }
}

/// Validated specification of how a recurring task generates occurrences.
class RecurrenceRuleSpec {
  RecurrenceRuleSpec({
    required this.type,
    required this.startDate,
    this.endDate,
    this.interval = 1,
    Set<int>? weekdays,
    this.dayOfMonth,
    this.customUnit,
  }) : weekdays = weekdays == null ? null : Set<int>.unmodifiable(weekdays) {
    DateTimeUtils.parseLocalDateKey(startDate);
    if (endDate != null) {
      DateTimeUtils.parseLocalDateKey(endDate!);
      if (endDate!.compareTo(startDate) < 0) {
        throw ArgumentError('endDate ($endDate) cannot precede startDate ($startDate)');
      }
    }
    if (interval < 1) {
      throw ArgumentError.value(interval, 'interval', 'Must be >= 1');
    }
    if (this.weekdays != null) {
      if (this.weekdays!.isEmpty) {
        throw ArgumentError('weekdays must not be empty when specified');
      }
      for (final day in this.weekdays!) {
        if (day < DateTime.monday || day > DateTime.sunday) {
          throw RangeError.range(day, 1, 7, 'weekday');
        }
      }
    }
    if (dayOfMonth != null && (dayOfMonth! < 1 || dayOfMonth! > 31)) {
      throw RangeError.range(dayOfMonth!, 1, 31, 'dayOfMonth');
    }
    if (type == RecurrenceType.weekdays &&
        (this.weekdays == null || this.weekdays!.isEmpty)) {
      throw ArgumentError('weekdays recurrence requires non-empty weekdays');
    }
    if (type == RecurrenceType.custom && customUnit == null) {
      throw ArgumentError('custom recurrence requires customUnit');
    }
  }

  final RecurrenceType type;
  final String startDate;
  final String? endDate;
  final int interval;
  final Set<int>? weekdays;
  final int? dayOfMonth;
  final CustomRecurrenceUnit? customUnit;

  /// Returns `true` if [date] matches this recurrence rule.
  bool matchesDate(DateTime date) =>
      matchesDateKey(DateTimeUtils.toLocalDateKey(date));

  /// Returns `true` if the local `YYYY-MM-DD` [dateKey] matches this rule.
  bool matchesDateKey(String dateKey) {
    if (dateKey.compareTo(startDate) < 0) return false;
    if (endDate != null && dateKey.compareTo(endDate!) > 0) return false;

    final step = interval < 1 ? 1 : interval;
    switch (type) {
      case RecurrenceType.daily:
        return DateTimeUtils.calendarDaysBetween(startDate, dateKey) % step ==
            0;
      case RecurrenceType.weekdays:
        final weekday = DateTimeUtils.isoWeekday(dateKey);
        return weekday >= DateTime.monday && weekday <= DateTime.friday;
      case RecurrenceType.weekly:
        return _matchesWeekly(dateKey, step);
      case RecurrenceType.monthly:
        return _matchesMonthly(dateKey, step);
      case RecurrenceType.custom:
        switch (customUnit ?? CustomRecurrenceUnit.days) {
          case CustomRecurrenceUnit.days:
            return DateTimeUtils.calendarDaysBetween(startDate, dateKey) %
                    step ==
                0;
          case CustomRecurrenceUnit.weeks:
            return _matchesWeekly(dateKey, step);
          case CustomRecurrenceUnit.months:
            return _matchesMonthly(dateKey, step);
        }
    }
  }

  bool _matchesWeekly(String dateKey, int step) {
    final targetWeekdays = (weekdays != null && weekdays!.isNotEmpty)
        ? weekdays!
        : <int>{DateTimeUtils.isoWeekday(startDate)};
    if (!targetWeekdays.contains(DateTimeUtils.isoWeekday(dateKey))) {
      return false;
    }
    final startWeek = DateTimeUtils.startOfIsoWeek(startDate);
    final dateWeek = DateTimeUtils.startOfIsoWeek(dateKey);
    final weekDiff = DateTimeUtils.calendarDaysBetween(startWeek, dateWeek) ~/ 7;
    return weekDiff % step == 0;
  }

  bool _matchesMonthly(String dateKey, int step) {
    final startDt = DateTimeUtils.parseLocalDateKey(startDate);
    final dateDt = DateTimeUtils.parseLocalDateKey(dateKey);
    final monthDiff =
        (dateDt.year - startDt.year) * 12 + (dateDt.month - startDt.month);
    if (monthDiff < 0 || monthDiff % step != 0) return false;
    final targetDay = dayOfMonth ?? startDt.day;
    final lastDayOfMonth = DateTime(dateDt.year, dateDt.month + 1, 0).day;
    final clampedDay = targetDay.clamp(1, lastDayOfMonth);
    return dateDt.day == clampedDay;
  }

  String toConfigurationJson() {
    return jsonEncode(<String, dynamic>{
      'interval': interval,
      if (weekdays != null) 'weekdays': (weekdays!.toList()..sort()),
      if (dayOfMonth != null) 'dayOfMonth': dayOfMonth,
      if (customUnit != null) 'unit': customUnit!.dbValue,
    });
  }

  factory RecurrenceRuleSpec.fromDatabase({
    required String recurrenceType,
    required String configurationJson,
    required String startDate,
    String? endDate,
  }) {
    final type = RecurrenceType.fromDb(recurrenceType);
    final decoded = jsonDecode(configurationJson) as Map<String, dynamic>;
    final rawWeekdays = decoded['weekdays'] as List<dynamic>?;
    final rawUnit = decoded['unit'] as String?;

    return RecurrenceRuleSpec(
      type: type,
      startDate: startDate,
      endDate: endDate,
      interval: (decoded['interval'] as num?)?.toInt() ?? 1,
      weekdays: rawWeekdays?.map((e) => (e as num).toInt()).toSet(),
      dayOfMonth: (decoded['dayOfMonth'] as num?)?.toInt(),
      customUnit: rawUnit == null ? null : CustomRecurrenceUnit.fromDb(rawUnit),
    );
  }
}
