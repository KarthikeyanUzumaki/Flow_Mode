import 'package:intl/intl.dart';

import '../../core/models/recurrence_models.dart';
import '../../core/utils/date_time_utils.dart';

abstract final class FormatUtils {
  static String formatMinutesOfDay(int minutesFromMidnight) {
    final hour24 = minutesFromMidnight ~/ 60;
    final minute = minutesFromMidnight % 60;
    final dt = DateTime(2026, 1, 1, hour24, minute);
    return DateFormat('h:mm a').format(dt);
  }

  static String formatTaskDueLabel({
    required String? dueDate,
    required int? dueTimeMinutes,
    required String todayKey,
  }) {
    if (dueDate == null) {
      return dueTimeMinutes == null
          ? 'No due date'
          : formatMinutesOfDay(dueTimeMinutes);
    }

    final tomorrowKey = DateTimeUtils.addCalendarDays(todayKey, 1);
    final yesterdayKey = DateTimeUtils.addCalendarDays(todayKey, -1);

    final String datePart;
    if (dueDate == todayKey) {
      datePart = 'Today';
    } else if (dueDate == tomorrowKey) {
      datePart = 'Tomorrow';
    } else if (dueDate == yesterdayKey) {
      datePart = 'Yesterday';
    } else {
      final parsed = DateTimeUtils.parseLocalDateKey(dueDate);
      final todayParsed = DateTimeUtils.parseLocalDateKey(todayKey);
      datePart = parsed.year == todayParsed.year
          ? DateFormat('d MMM').format(parsed)
          : DateFormat('d MMM yyyy').format(parsed);
    }

    if (dueTimeMinutes == null) return datePart;
    return '$datePart \u00B7 ${formatMinutesOfDay(dueTimeMinutes)}';
  }

  static String formatDurationSummary(int totalSeconds) {
    if (totalSeconds <= 0) return '0m';
    final totalMinutes = totalSeconds ~/ 60;
    if (totalMinutes == 0) return '${totalSeconds}s';
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours == 0) return '${minutes}m';
    if (minutes == 0) return '${hours}h';
    return '${hours}h ${minutes}m';
  }

  static String formatGoalMinutes(int minutes) {
    final hours = minutes ~/ 60;
    final rem = minutes % 60;
    if (hours == 0) return '$rem min';
    if (rem == 0) return '$hours ${hours == 1 ? 'hour' : 'hours'}';
    return '${hours}h ${rem}m';
  }

  static String formatRecurrenceSummary(RecurrenceRuleSpec? rule) {
    if (rule == null) return 'Repeats';
    const weekdayNames = <int, String>{
      DateTime.monday: 'Mon',
      DateTime.tuesday: 'Tue',
      DateTime.wednesday: 'Wed',
      DateTime.thursday: 'Thu',
      DateTime.friday: 'Fri',
      DateTime.saturday: 'Sat',
      DateTime.sunday: 'Sun',
    };

    switch (rule.type) {
      case RecurrenceType.daily:
        return rule.interval == 1
            ? 'Every day'
            : 'Every ${rule.interval} days';
      case RecurrenceType.weekdays:
        final days = (rule.weekdays?.toList() ?? <int>[])..sort();
        return days.map((d) => weekdayNames[d] ?? '').join(', ');
      case RecurrenceType.weekly:
        final days = (rule.weekdays?.toList() ?? <int>[])..sort();
        final dayStr = days.isEmpty
            ? ''
            : ' (${days.map((d) => weekdayNames[d] ?? '').join(', ')})';
        return rule.interval == 1
            ? 'Every week$dayStr'
            : 'Every ${rule.interval} weeks$dayStr';
      case RecurrenceType.monthly:
        final day = rule.dayOfMonth ??
            DateTimeUtils.parseLocalDateKey(rule.startDate).day;
        return rule.interval == 1
            ? 'Monthly on day $day'
            : 'Every ${rule.interval} months on day $day';
      case RecurrenceType.custom:
        final unit = rule.customUnit?.dbValue ?? 'days';
        return 'Every ${rule.interval} $unit';
    }
  }
}
