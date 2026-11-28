import 'dart:math' as math;

/// Timezone-safe calendar date (`YYYY-MM-DD`) and local boundary utilities.
///
/// Calendar day arithmetic always operates on integer `(year, month, day)`
/// components via `DateTime(y, m, d)` or `DateTime.utc(y, m, d)` so DST
/// 23-hour/25-hour transitions never shift calendar days.
abstract final class DateTimeUtils {
  static final RegExp _dateKeyRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Formats a local [DateTime] (or converts UTC input to local) as `YYYY-MM-DD`.
  static String toLocalDateKey(DateTime dateTime) {
    final local = dateTime.isUtc ? dateTime.toLocal() : dateTime;
    return formatDateParts(local.year, local.month, local.day);
  }

  /// Formats explicit calendar parts as `YYYY-MM-DD`.
  static String formatDateParts(int year, int month, int day) {
    final y = year.toString().padLeft(4, '0');
    final m = month.toString().padLeft(2, '0');
    final d = day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Validates and parses a `YYYY-MM-DD` string into a local midnight [DateTime].
  static DateTime parseLocalDateKey(String dateKey) {
    if (!_dateKeyRegex.hasMatch(dateKey)) {
      throw ArgumentError.value(dateKey, 'dateKey', 'Expected YYYY-MM-DD format');
    }
    final parts = dateKey.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final day = int.parse(parts[2]);

    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      throw ArgumentError.value(dateKey, 'dateKey', 'Invalid calendar date');
    }
    return parsed;
  }

  /// Returns whether [dateKey] is a syntactically and calendrically valid date.
  static bool isValidDateKey(String dateKey) {
    try {
      parseLocalDateKey(dateKey);
      return true;
    } on ArgumentError {
      return false;
    }
  }

  /// Adds [days] calendar days without DST hour drift.
  static String addCalendarDays(String dateKey, int days) {
    final dt = parseLocalDateKey(dateKey);
    final shifted = DateTime(dt.year, dt.month, dt.day + days);
    return formatDateParts(shifted.year, shifted.month, shifted.day);
  }

  /// Returns number of days in [month] (`1..12`) of [year], accounting for leap years.
  static int daysInMonth(int year, int month) {
    return DateTime(year, month + 1, 0).day;
  }

  /// Returns `true` if [year] is a Gregorian leap year.
  static bool isLeapYear(int year) {
    return (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
  }

  /// Adds [months] calendar months, preserving [targetDayOfMonth] clamped to month length.
  static String addCalendarMonths(
    String dateKey,
    int months, {
    int? targetDayOfMonth,
  }) {
    final dt = parseLocalDateKey(dateKey);
    final zeroBasedMonth = dt.year * 12 + (dt.month - 1) + months;
    final targetYear = zeroBasedMonth ~/ 12;
    final targetMonth = (zeroBasedMonth % 12) + 1;
    final desiredDay = targetDayOfMonth ?? dt.day;
    final clampedDay = math.min(
      math.max(1, desiredDay),
      daysInMonth(targetYear, targetMonth),
    );
    return formatDateParts(targetYear, targetMonth, clampedDay);
  }

  /// Signed exact number of calendar days from [fromDateKey] to [toDateKey].
  static int calendarDaysBetween(String fromDateKey, String toDateKey) {
    final from = parseLocalDateKey(fromDateKey);
    final to = parseLocalDateKey(toDateKey);
    final fromUtc = DateTime.utc(from.year, from.month, from.day);
    final toUtc = DateTime.utc(to.year, to.month, to.day);
    return toUtc.difference(fromUtc).inDays;
  }

  /// ISO weekday (`1 = Monday .. 7 = Sunday`) for [dateKey].
  static int isoWeekday(String dateKey) {
    return parseLocalDateKey(dateKey).weekday;
  }

  /// Monday `YYYY-MM-DD` of the ISO week containing [dateKey].
  static String startOfIsoWeek(String dateKey) {
    final weekday = isoWeekday(dateKey);
    return addCalendarDays(dateKey, -(weekday - 1));
  }

  /// Local day boundaries `[startUtcMs, endUtcMs)` for [dateKey].
  static ({int startUtcMs, int endUtcMs}) localDayBoundsUtcMs(String dateKey) {
    final startLocal = parseLocalDateKey(dateKey);
    final endLocal = DateTime(startLocal.year, startLocal.month, startLocal.day + 1);
    return (
      startUtcMs: startLocal.toUtc().millisecondsSinceEpoch,
      endUtcMs: endLocal.toUtc().millisecondsSinceEpoch,
    );
  }

  /// Combines [dateKey] and [minutesFromMidnight] (`0..1439`) into UTC epoch ms.
  static int combineLocalDateAndMinutesToUtcMs(
    String dateKey,
    int minutesFromMidnight,
  ) {
    if (minutesFromMidnight < 0 || minutesFromMidnight >= 1440) {
      throw RangeError.range(minutesFromMidnight, 0, 1439, 'minutesFromMidnight');
    }
    final dt = parseLocalDateKey(dateKey);
    final localDateTime = DateTime(
      dt.year,
      dt.month,
      dt.day,
      minutesFromMidnight ~/ 60,
      minutesFromMidnight % 60,
    );
    return localDateTime.toUtc().millisecondsSinceEpoch;
  }

  /// Converts a UTC epoch millisecond instant into local calendar date and UTC offset.
  ///
  /// [fixedOffset] allows deterministic testing across simulated timezone offsets.
  static ({String localDate, int utcOffsetMinutes}) localDateAndOffsetFromUtcMs(
    int utcMs, {
    Duration? fixedOffset,
  }) {
    final utc = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true);
    if (fixedOffset != null) {
      final shifted = utc.add(fixedOffset);
      return (
        localDate: formatDateParts(shifted.year, shifted.month, shifted.day),
        utcOffsetMinutes: fixedOffset.inMinutes,
      );
    }
    final local = utc.toLocal();
    return (
      localDate: formatDateParts(local.year, local.month, local.day),
      utcOffsetMinutes: local.timeZoneOffset.inMinutes,
    );
  }

  /// Lexicographical min/max helpers for `YYYY-MM-DD` strings.
  static String maxDateKey(String a, String b) => a.compareTo(b) >= 0 ? a : b;
  static String minDateKey(String a, String b) => a.compareTo(b) <= 0 ? a : b;
}
