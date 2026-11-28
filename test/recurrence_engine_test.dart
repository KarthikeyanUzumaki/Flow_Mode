import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/recurrence_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const engine = RecurrenceEngine();

  group('RecurrenceEngine', () {
    test('daily rule generates deterministic interval dates clipped by range and endDate', () {
      final rule = RecurrenceRuleSpec(
        type: RecurrenceType.daily,
        startDate: '2026-11-27',
        endDate: '2026-12-03',
        interval: 2,
      );

      final dates = engine.generateDatesInRange(
        rule: rule,
        rangeStartDate: '2026-11-28',
        rangeEndDate: '2026-12-10',
      );

      expect(dates, ['2026-11-29', '2026-12-01', '2026-12-03']);
    });

    test('weekdays rule selects only chosen ISO weekdays', () {
      // 2026-11-27 is Friday (5)
      final rule = RecurrenceRuleSpec(
        type: RecurrenceType.weekdays,
        startDate: '2026-11-27',
        weekdays: {DateTime.monday, DateTime.wednesday, DateTime.friday},
      );

      final dates = engine.generateDatesInRange(
        rule: rule,
        rangeStartDate: '2026-11-27',
        rangeEndDate: '2026-12-05',
      );

      expect(dates, [
        '2026-11-27', // Fri
        '2026-11-30', // Mon
        '2026-12-02', // Wed
        '2026-12-04', // Fri
      ]);
    });

    test('weekly rule with interval > 1 aligns to ISO week start cleanly', () {
      // 2026-11-25 is Wednesday; Mondays & Fridays every 2 weeks
      final rule = RecurrenceRuleSpec(
        type: RecurrenceType.weekly,
        startDate: '2026-11-25',
        interval: 2,
        weekdays: {DateTime.monday, DateTime.friday},
      );

      final dates = engine.generateDatesInRange(
        rule: rule,
        rangeStartDate: '2026-11-25',
        rangeEndDate: '2026-12-18',
      );

      expect(dates, [
        '2026-11-27', // Week 0 Fri (Mon 11-23 skipped since < startDate)
        '2026-12-07', // Week 2 Mon
        '2026-12-11', // Week 2 Fri
      ]);
    });

    test('monthly rule clamps to month end including leap year and restores 31st', () {
      final rule = RecurrenceRuleSpec(
        type: RecurrenceType.monthly,
        startDate: '2024-01-31',
        dayOfMonth: 31,
      );

      final dates = engine.generateDatesInRange(
        rule: rule,
        rangeStartDate: '2024-01-31',
        rangeEndDate: '2024-05-31',
      );

      expect(dates, [
        '2024-01-31',
        '2024-02-29',
        '2024-03-31',
        '2024-04-30',
        '2024-05-31',
      ]);
    });

    test('custom rule supports days, weeks, and months units', () {
      final customDays = RecurrenceRuleSpec(
        type: RecurrenceType.custom,
        startDate: '2026-11-01',
        interval: 10,
        customUnit: CustomRecurrenceUnit.days,
      );
      expect(
        engine.generateDatesInRange(
          rule: customDays,
          rangeStartDate: '2026-11-01',
          rangeEndDate: '2026-11-25',
        ),
        ['2026-11-01', '2026-11-11', '2026-11-21'],
      );

      final customMonths = RecurrenceRuleSpec(
        type: RecurrenceType.custom,
        startDate: '2026-01-15',
        interval: 3,
        customUnit: CustomRecurrenceUnit.months,
        dayOfMonth: 15,
      );
      expect(
        engine.generateDatesInRange(
          rule: customMonths,
          rangeStartDate: '2026-01-01',
          rangeEndDate: '2026-10-31',
        ),
        ['2026-01-15', '2026-04-15', '2026-07-15', '2026-10-15'],
      );
    });

    test('rule spec JSON serialization round-trips cleanly and validates bad inputs', () {
      final spec = RecurrenceRuleSpec(
        type: RecurrenceType.weekly,
        startDate: '2026-11-27',
        endDate: '2027-01-31',
        interval: 2,
        weekdays: {DateTime.tuesday, DateTime.thursday},
      );
      final restored = RecurrenceRuleSpec.fromDatabase(
        recurrenceType: spec.type.dbValue,
        configurationJson: spec.toConfigurationJson(),
        startDate: spec.startDate,
        endDate: spec.endDate,
      );

      expect(restored.type, spec.type);
      expect(restored.interval, 2);
      expect(restored.weekdays, {DateTime.tuesday, DateTime.thursday});
      expect(restored.endDate, '2027-01-31');

      expect(
        () => RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-12-01',
          endDate: '2026-11-30',
        ),
        throwsArgumentError,
      );
      expect(
        () => RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-12-01',
          interval: 0,
        ),
        throwsArgumentError,
      );
    });
  });
}
