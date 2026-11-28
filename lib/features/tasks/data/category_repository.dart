import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../domain/task_models.dart';

class CategoryRepository {
  CategoryRepository({
    required this._db,
    Uuid? uuid,
    DateTime Function()? nowProvider,
  })  : _uuid = uuid ?? const Uuid(),
        _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final Uuid _uuid;
  final DateTime Function() _nowProvider;

  Stream<List<CategoryItem>> watchCategories() {
    return _db.categoryDao.watchAllCategories().map(
          (rows) => rows.map(_mapRow).toList(),
        );
  }

  Future<List<CategoryItem>> getCategories() async {
    final rows = await _db.categoryDao.getAllCategories();
    return rows.map(_mapRow).toList();
  }

  Future<CategoryItem> createCategory({
    required String name,
    required int colour,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Category name must not be empty');
    }

    final existing = await _db.categoryDao.findByNameIgnoreCase(trimmed);
    if (existing != null) {
      throw DuplicateCategoryException(trimmed);
    }

    final existingAll = await _db.categoryDao.getAllCategories();
    final nextSort = existingAll.isEmpty
        ? 0
        : existingAll.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b) + 1;

    final id = _uuid.v4();
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.categoryDao.insertCategory(
      CategoriesCompanion.insert(
        id: id,
        name: trimmed,
        colour: colour,
        isDefault: const Value(false),
        sortOrder: Value(nextSort),
        createdAt: nowMs,
      ),
    );

    return CategoryItem(
      id: id,
      name: trimmed,
      colour: colour,
      isDefault: false,
      sortOrder: nextSort,
      createdAtMs: nowMs,
    );
  }

  Future<void> updateCategory({
    required String id,
    String? name,
    int? colour,
  }) async {
    final existing = await _db.categoryDao.getCategoryById(id);
    if (existing == null) {
      throw StateError('Category $id not found');
    }

    String? newName;
    if (name != null) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) {
        throw ArgumentError('Category name must not be empty');
      }
      final collision = await _db.categoryDao.findByNameIgnoreCase(trimmed);
      if (collision != null && collision.id != id) {
        throw DuplicateCategoryException(trimmed);
      }
      newName = trimmed;
    }

    await _db.categoryDao.updateCategory(
      id,
      CategoriesCompanion(
        name: newName != null ? Value(newName) : const Value.absent(),
        colour: colour != null ? Value(colour) : const Value.absent(),
      ),
    );
  }

  Future<void> deleteCustomCategory(String id) async {
    final existing = await _db.categoryDao.getCategoryById(id);
    if (existing == null) return;
    if (existing.isDefault) {
      throw StateError('Default category "${existing.name}" cannot be deleted.');
    }
    await _db.categoryDao.deleteCategoryById(id);
  }

  static CategoryItem _mapRow(CategoryRow row) {
    return CategoryItem(
      id: row.id,
      name: row.name,
      colour: row.colour,
      isDefault: row.isDefault,
      sortOrder: row.sortOrder,
      createdAtMs: row.createdAt,
    );
  }
}

final categoryRepositoryProvider = Provider<CategoryRepository>((ref) {
  return CategoryRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
