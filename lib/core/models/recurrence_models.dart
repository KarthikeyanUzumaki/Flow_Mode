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
