import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/services/json_task_import_service.dart';
import '../../../../core/utils/clock_provider.dart';

/// Opens the [JsonTaskImportSheet] modal bottom sheet for offline batch import.
Future<JsonImportResult?> showJsonTaskImportSheet(BuildContext context) {
  return showModalBottomSheet<JsonImportResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const JsonTaskImportSheet(),
  );
}

/// Offline JSON task batch-import sheet with template copy, clipboard paste,
/// and live validation preview.
class JsonTaskImportSheet extends ConsumerStatefulWidget {
  const JsonTaskImportSheet({super.key});

  @override
  ConsumerState<JsonTaskImportSheet> createState() =>
      _JsonTaskImportSheetState();
}

class _JsonTaskImportSheetState extends ConsumerState<JsonTaskImportSheet> {
  late final TextEditingController _controller;
  JsonTaskPreview _preview = const JsonTaskPreview(
    validTasks: <ParsedJsonTaskItem>[],
    errors: <String>[],
    totalItems: 0,
  );
  bool _importing = false;
  bool _copiedTemplate = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _revalidate(String raw) {
    final now = ref.read(nowProvider)();
    setState(() {
      _preview = raw.trim().isEmpty
          ? const JsonTaskPreview(
              validTasks: <ParsedJsonTaskItem>[],
              errors: <String>[],
              totalItems: 0,
            )
          : JsonTaskImportService.parseJson(raw, now: now);
    });
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted) return;
    if (text == null || text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clipboard is empty.')),
      );
      return;
    }
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
    _revalidate(text);
  }

  Future<void> _copySampleTemplate() async {
    await Clipboard.setData(
      const ClipboardData(text: kJsonTaskImportTemplate),
    );
    if (!mounted) return;
    setState(() => _copiedTemplate = true);
    if (_controller.text.trim().isEmpty) {
      _controller.text = kJsonTaskImportTemplate;
      _revalidate(kJsonTaskImportTemplate);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Sample JSON template copied.')),
    );
  }

  Future<void> _handleImport() async {
    if (_importing || !_preview.hasValidTasks) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _importing = true);

    try {
      final result = await ref
          .read(jsonTaskImportServiceProvider)
          .importJson(_controller.text);
      if (!mounted) return;
      Navigator.of(context).pop(result);

      final summary = result.skippedCount > 0
          ? 'Imported ${result.importedCount} task(s) (${result.skippedCount} skipped).'
          : 'Imported ${result.importedCount} ${result.importedCount == 1 ? 'task' : 'tasks'}.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(summary)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _importing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final hasInput = _controller.text.trim().isNotEmpty;
    final validCount = _preview.validCount;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(top: BorderSide(color: colors.divider)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.pageHorizontal,
          AppSpacing.sm,
          AppSpacing.pageHorizontal,
          AppSpacing.xl + bottomInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colors.surfaceSubtle,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.divider),
                  ),
                  child: Icon(
                    Icons.data_object_rounded,
                    size: 20,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Import Tasks (JSON)',
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                      Text(
                        'Paste a single {...} object or an array [{...}] for offline batch import.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () {
                    FocusManager.instance.primaryFocus?.unfocus();
                    Navigator.of(context).pop();
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('json_import_paste_button'),
                    onPressed: _importing ? null : _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('Paste from Clipboard'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('json_import_template_button'),
                    onPressed: _importing ? null : _copySampleTemplate,
                    icon: Icon(
                      _copiedTemplate
                          ? Icons.check_rounded
                          : Icons.copy_all_outlined,
                      size: 16,
                    ),
                    label: Text(
                      _copiedTemplate
                          ? 'Template Copied'
                          : 'Copy Sample Template',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              key: const ValueKey('json_import_text_field'),
              controller: _controller,
              minLines: 7,
              maxLines: 12,
              keyboardType: TextInputType.multiline,
              style: textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                height: 1.4,
              ),
              onChanged: _revalidate,
              decoration: InputDecoration(
                hintText: kJsonTaskImportTemplate,
                alignLabelWithHint: true,
                filled: true,
                fillColor: colors.surface,
              ),
            ),
            if (hasInput) ...[
              const SizedBox(height: AppSpacing.md),
              _ValidationPreviewBox(preview: _preview),
            ],
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              key: const ValueKey('json_import_submit_button'),
              onPressed:
                  (!_preview.hasValidTasks || _importing) ? null : _handleImport,
              icon: _importing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_done_rounded, size: 18),
              label: Text(
                validCount > 0
                    ? 'Import $validCount ${validCount == 1 ? 'Task' : 'Tasks'}'
                    : 'Import Tasks',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ValidationPreviewBox extends StatelessWidget {
  const _ValidationPreviewBox({required this.preview});

  final JsonTaskPreview preview;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final hasErrors = preview.errors.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hasErrors && preview.validCount == 0
              ? colors.danger.withValues(alpha: 0.5)
              : colors.divider,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                preview.validCount > 0
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 16,
                color: preview.validCount > 0 ? colors.success : colors.danger,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  preview.validCount > 0
                      ? 'Ready: ${preview.validCount} valid ${preview.validCount == 1 ? 'task' : 'tasks'}${preview.skippedCount > 0 ? ' • ${preview.skippedCount} invalid' : ''}'
                      : 'No valid tasks detected (${preview.errors.length} issue${preview.errors.length == 1 ? '' : 's'})',
                  style: textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (hasErrors) ...[
            const SizedBox(height: 6),
            for (final err in preview.errors.take(4))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '\u2022 $err',
                  style: textTheme.bodySmall?.copyWith(color: colors.danger),
                ),
              ),
            if (preview.errors.length > 4)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '+ ${preview.errors.length - 4} more issue(s)',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
