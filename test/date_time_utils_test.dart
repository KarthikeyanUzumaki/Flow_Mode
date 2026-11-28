import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DateTimeUtils', () {
    test('validates leap-year and invalid calendar dates strictly', () {
      expect(DateTimeUtils.isValidDateKey('2024-02-29'), isTrue);
      expect(DateTimeUtils.isValidDateKey('2028-02-29'), isTrue);
      expect(DateTimeUtils.isValidDateKey('2026-02-29'), isFalse);
      expect(DateTimeUtils.isValidDateKey('2026-04-31'), isFalse);
      expect(DateTimeUtils.isValidDateKey('2026-13-01'), isFalse);
      expect(DateTimeUtils.isValidDateKey('26-11-27'), isFalse);

      expect(DateTimeUtils.isLeapYear(2024), isTrue);
      expect(DateTimeUtils.isLeapYear(2100), isFalse);
      expect(DateTimeUtils.isLeapYear(2000), isTrue);
      expect(DateTimeUtils.daysInMonth(2024, 2), 29);
      expect(DateTimeUtils.daysInMonth(2026, 2), 28);
    });

    test('adds calendar days across month, leap-year, and year boundaries', () {
      expect(DateTimeUtils.addCalendarDays('2026-12-31', 1), '2027-01-01');
      expect(DateTimeUtils.addCalendarDays('2027-01-01', -1), '2026-12-31');
      expect(DateTimeUtils.addCalendarDays('2024-02-28', 1), '2024-02-29');
      expect(DateTimeUtils.addCalendarDays('2024-02-29', 1), '2024-03-01');
      expect(DateTimeUtils.addCalendarDays('2026-02-28', 1), '2026-03-01');
    });

    test('adds calendar months with end-of-month clamping and target day retention', () {
      expect(
        DateTimeUtils.addCalendarMonths('2026-01-31', 1, targetDayOfMonth: 31),
        '2026-02-28',
      );
      expect(
        DateTimeUtils.addCalendarMonths('2026-01-31', 2, targetDayOfMonth: 31),
        '2026-03-31',
      );
      expect(
        DateTimeUtils.addCalendarMonths('2024-01-31', 1, targetDayOfMonth: 31),
        '2024-02-29',
      );
    });

    test('computes local calendar dates across timezone boundaries accurately', () {
      final utcMs = DateTime.utc(2026, 11, 27, 20, 0).millisecondsSinceEpoch;

      final india = DateTimeUtils.localDateAndOffsetFromUtcMs(
        utcMs,
        fixedOffset: const Duration(hours: 5, minutes: 30),
      );
      expect(india.localDate, '2026-11-28');
      expect(india.utcOffsetMinutes, 330);

      final newYork = DateTimeUtils.localDateAndOffsetFromUtcMs(
        utcMs,
        fixedOffset: const Duration(hours: -5),
      );
      expect(newYork.localDate, '2026-11-27');
      expect(newYork.utcOffsetMinutes, -300);
    });

    test('calendarDaysBetween is exact regardless of DST', () {
      expect(
        DateTimeUtils.calendarDaysBetween('2026-03-01', '2026-04-01'),
        31,
      );
      expect(
        DateTimeUtils.calendarDaysBetween('2024-02-01', '2024-03-01'),
        29,
      );
    });
  });
}
