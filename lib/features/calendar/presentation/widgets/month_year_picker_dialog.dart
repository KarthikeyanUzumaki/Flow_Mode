import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../domain/calendar_models.dart';

/// Clean modal dialog enabling quick year and month jumping.
Future<CalendarMonthYear?> showMonthYearPickerDialog(
  BuildContext context, {
  required CalendarMonthYear initial,
}) {
  return showDialog<CalendarMonthYear>(
    context: context,
    builder: (_) => _MonthYearPickerDialog(initial: initial),
  );
}

class _MonthYearPickerDialog extends StatefulWidget {
  const _MonthYearPickerDialog({required this.initial});

  final CalendarMonthYear initial;

  @override
  State<_MonthYearPickerDialog> createState() => _MonthYearPickerDialogState();
}

class _MonthYearPickerDialogState extends State<_MonthYearPickerDialog> {
  late int _year;
  late int _month;

  @override
  void initState() {
    super.initState();
    _year = widget.initial.year;
    _month = widget.initial.month;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            tooltip: 'Previous year',
            onPressed: _year > 2020 ? () => setState(() => _year--) : null,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          Text('$_year', style: textTheme.titleLarge),
          IconButton(
            tooltip: 'Next year',
            onPressed: _year < 2100 ? () => setState(() => _year++) : null,
            icon: const Icon(Icons.chevron_right_rounded),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < 4; row++) ...[
            Row(
              children: [
                for (var col = 0; col < 3; col++) ...[
                  Expanded(
                    child: _buildMonthCell(
                      context,
                      row * 3 + col + 1,
                      colors,
                      textTheme,
                    ),
                  ),
                  if (col < 2) const SizedBox(width: AppSpacing.xs),
                ],
              ],
            ),
            if (row < 3) const SizedBox(height: AppSpacing.xs),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildMonthCell(
    BuildContext context,
    int monthNum,
    AppColors colors,
    TextTheme textTheme,
  ) {
    final label = DateFormat('MMM').format(DateTime(_year, monthNum, 1));
    final selected = monthNum == _month;
    return InkWell(
      onTap: () => Navigator.of(context).pop(
        CalendarMonthYear(_year, monthNum),
      ),
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.accent : colors.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: Text(
          label,
          style: textTheme.labelLarge?.copyWith(
            color: selected ? Colors.white : colors.textPrimary,
          ),
        ),
      ),
    );
  }
}
