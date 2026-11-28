import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';

/// Instruction snippet meant for pasting into Gemini's "Saved Info" settings.
const String kGeminiSavedInfoInstruction =
    'Whenever I ask you to log or set a task in Google Tasks for Flow Mode, '
    'put a clean title without filler words and put the metadata tags in the '
    'notes field using: @daily for everyday tasks, @weekly or @days:mon,tue '
    'for weekly tasks, #high/#medium/#low for priority, @HH:mm for time, and '
    '#study/#work/#personal for category.';

/// Presents the [GeminiTaskGuideSheet] modal bottom sheet.
Future<void> showGeminiTaskGuideSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const GeminiTaskGuideSheet(),
  );
}

/// Interactive guide explaining how to log tasks via Gemini + Google Tasks
/// with one-tap copy of the Gemini Saved Info instruction.
class GeminiTaskGuideSheet extends StatefulWidget {
  const GeminiTaskGuideSheet({super.key});

  @override
  State<GeminiTaskGuideSheet> createState() => _GeminiTaskGuideSheetState();
}

class _GeminiTaskGuideSheetState extends State<GeminiTaskGuideSheet> {
  static const List<FontFeature> _tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  bool _copied = false;

  Future<void> _copyInstruction() async {
    await Clipboard.setData(
      const ClipboardData(text: kGeminiSavedInfoInstruction),
    );
    unawaited(HapticFeedback.lightImpact());
    if (!mounted) return;
    setState(() => _copied = true);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('Copied! Paste into Gemini Saved Info'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: Container(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(top: BorderSide(color: colors.divider)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.md,
                AppSpacing.pageHorizontal,
                AppSpacing.xxl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.divider,
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Log Tasks with Gemini',
                              style: textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Speak or type tasks in Gemini and sync them automatically into Flow Mode.',
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'STEP 1 \u2022 GEMINI SAVED INFO RULE',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.divider),
                    ),
                    child: Text(
                      kGeminiSavedInfoInstruction,
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: colors.textPrimary,
                        height: 1.45,
                        fontFeatures: _tabularFigures,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(
                    onPressed: _copyInstruction,
                    icon: Icon(
                      _copied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _copied
                          ? 'Copied! Paste into Gemini Saved Info'
                          : 'Copy Gemini Instruction',
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  Text(
                    'STEP 2 \u2022 TAGS & NATURAL LANGUAGE',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.background,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: colors.divider),
                    ),
                    child: const Column(
                      children: [
                        _CheatSheetRow(
                          title: 'Repeat Daily',
                          tags: <String>['@daily', 'everyday'],
                          outcome: 'Repeats every day',
                        ),
                        SizedBox(height: AppSpacing.sm),
                        _CheatSheetRow(
                          title: 'Specific Days',
                          tags: <String>['@days:mon,wed,fri', 'weekdays'],
                          outcome: 'Weekly schedule',
                        ),
                        SizedBox(height: AppSpacing.sm),
                        _CheatSheetRow(
                          title: 'Priority',
                          tags: <String>['#high', '#medium', '#low'],
                          outcome: 'Priority sections',
                        ),
                        SizedBox(height: AppSpacing.sm),
                        _CheatSheetRow(
                          title: 'Time & Duration',
                          tags: <String>['@19:30', '@7:30pm', '~60m'],
                          outcome: 'Scheduled time & focus duration',
                        ),
                        SizedBox(height: AppSpacing.sm),
                        _CheatSheetRow(
                          title: 'Category',
                          tags: <String>[
                            '#study',
                            '#work',
                            '#personal',
                            '#fitness',
                          ],
                          outcome: 'Auto-categorized',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'LIVE EXAMPLE PREVIEW',
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.surfaceSubtle,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: colors.divider),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Title: Write STM32 driver  |  Notes: #high @19:30 @daily #study',
                          style: textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                            color: colors.textPrimary,
                            fontFeatures: _tabularFigures,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Divider(height: 1, color: colors.divider),
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 16,
                              color: colors.accent,
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Expanded(
                              child: Text(
                                'High Priority \u2022 Study \u2022 7:30 PM \u2022 Daily',
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: colors.accent,
                                  fontFeatures: _tabularFigures,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CheatSheetRow extends StatelessWidget {
  const _CheatSheetRow({
    required this.title,
    required this.tags,
    required this.outcome,
  });

  final String title;
  final List<String> tags;
  final String outcome;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final tag in tags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(color: colors.divider),
                      ),
                      child: Text(
                        tag,
                        style: textTheme.labelSmall?.copyWith(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          flex: 4,
          child: Text(
            outcome,
            textAlign: TextAlign.right,
            style: textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
