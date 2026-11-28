import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/categories_table.dart';

part 'category_dao.g.dart';

@DriftAccessor(tables: [Categories])
class CategoryDao extends DatabaseAccessor<AppDatabase>
    with _$CategoryDaoMixin {
  CategoryDao(super.db);

  Stream<List<CategoryRow>> watchAllCategories() {
    return (select(categories)
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.name),
          ]))
        .watch();
  }

  Future<List<CategoryRow>> getAllCategories() {
    return (select(categories)
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.name),
          ]))
        .get();
  }

  Future<CategoryRow?> getCategoryById(String id) {
    return (select(categories)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<CategoryRow?> findByNameIgnoreCase(String name) async {
    final rows = await customSelect(
      'SELECT * FROM categories WHERE lower(name) = lower(?) LIMIT 1',
      variables: [Variable.withString(name)],
      readsFrom: {categories},
    ).get();
    if (rows.isEmpty) return null;
    return categories.map(rows.first.data);
  }

  Future<void> insertCategory(CategoriesCompanion entry) {
    return into(categories).insert(entry);
  }

  Future<int> updateCategory(String id, CategoriesCompanion companion) {
    return (update(categories)..where((t) => t.id.equals(id))).write(companion);
  }

  Future<int> deleteCategoryById(String id) {
    return (delete(categories)..where((t) => t.id.equals(id))).go();
  }
}
