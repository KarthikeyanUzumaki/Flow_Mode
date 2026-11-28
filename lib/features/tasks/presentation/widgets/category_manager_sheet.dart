import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../shared/widgets/confirm_dialog.dart';
import '../../data/category_repository.dart';
import '../../domain/task_models.dart';
import '../tasks_providers.dart';

const List<int> kCategoryColorPalette = <int>[
  0xFFD3432B,
  0xFF4B6CB7,
  0xFF2E8B57,
  0xFF7C5CBF,
  0xFF0D9488,
  0xFFC98A2E,
  0xFF5B6B7C,
  0xFFB85475,
];

/// Modal sheet to view, create, edit, and delete custom categories.
Future<void> showCategoryManagerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _CategoryManagerSheet(),
  );
}

class _CategoryManagerSheet extends ConsumerWidget {
  const _CategoryManagerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoriesAsync = ref.watch(categoriesProvider);
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.45,
        maxChildSize: 0.9,
        builder: (context, scrollController) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.pageHorizontal,
                  AppSpacing.lg,
                  AppSpacing.pageHorizontal,
                  AppSpacing.md,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Categories', style: textTheme.titleLarge),
                    ),
                    FilledButton.icon(
                      onPressed: () => _showCategoryEditorDialog(context, ref),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New'),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.divider),
              Expanded(
                child: categoriesAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (err, _) => Center(child: Text('Error: $err')),
                  data: (cats) => ListView.separated(
                    controller: scrollController,
                    padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
                    itemCount: cats.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: colors.divider),
                    itemBuilder: (context, index) {
                      final cat = cats[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: Color(cat.colour),
                            shape: BoxShape.circle,
                          ),
                        ),
                        title: Text(cat.name, style: textTheme.bodyLarge),
                        subtitle: cat.isDefault
                            ? Text('Default category', style: textTheme.bodySmall)
                            : null,
                        trailing: cat.isDefault
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Edit category',
                                    icon: const Icon(Icons.edit_outlined, size: 20),
                                    onPressed: () => _showCategoryEditorDialog(
                                      context,
                                      ref,
                                      existing: cat,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete category',
                                    icon: Icon(
                                      Icons.delete_outline_rounded,
                                      color: colors.danger,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      final confirmed = await showFlowConfirmDialog(
                                        context,
                                        title: 'Delete category?',
                                        message:
                                            'Tasks using "${cat.name}" will remain intact without a category.',
                                        confirmLabel: 'Delete',
                                        isDestructive: true,
                                      );
                                      if (confirmed) {
                                        await ref
                                            .read(categoryRepositoryProvider)
                                            .deleteCustomCategory(cat.id);
                                      }
                                    },
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

Future<CategoryItem?> showQuickCreateCategoryDialog(
  BuildContext context,
  WidgetRef ref,
) {
  return _showCategoryEditorDialog(context, ref);
}

Future<CategoryItem?> _showCategoryEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  CategoryItem? existing,
}) {
  return showDialog<CategoryItem?>(
    context: context,
    builder: (_) => _CategoryEditorDialog(existing: existing),
  );
}

class _CategoryEditorDialog extends ConsumerStatefulWidget {
  const _CategoryEditorDialog({this.existing});

  final CategoryItem? existing;

  @override
  ConsumerState<_CategoryEditorDialog> createState() =>
      _CategoryEditorDialogState();
}

class _CategoryEditorDialogState extends ConsumerState<_CategoryEditorDialog> {
  late final TextEditingController _nameCtrl;
  late int _selectedColor;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _selectedColor = widget.existing?.colour ?? kCategoryColorPalette.first;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = 'Please enter a category name.');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final repo = ref.read(categoryRepositoryProvider);
      if (widget.existing == null) {
        final created = await repo.createCategory(
          name: name,
          colour: _selectedColor,
        );
        if (mounted) Navigator.of(context).pop(created);
      } else {
        await repo.updateCategory(
          id: widget.existing!.id,
          name: name,
          colour: _selectedColor,
        );
        if (mounted) Navigator.of(context).pop();
      }
    } on DuplicateCategoryException {
      if (mounted) {
        setState(() {
          _errorText = 'A category with this name already exists.';
          _saving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = 'Could not save category: $e';
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final isEdit = widget.existing != null;

    return AlertDialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      title: Text(isEdit ? 'Edit category' : 'New category'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
              hintText: 'Category name',
              errorText: _errorText,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppSpacing.lg),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final colour in kCategoryColorPalette)
                GestureDetector(
                  onTap: () => setState(() => _selectedColor = colour),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Color(colour),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _selectedColor == colour
                            ? colors.textPrimary
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}
