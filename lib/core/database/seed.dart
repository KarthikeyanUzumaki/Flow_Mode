import 'package:drift/drift.dart';

import 'app_database.dart';

class DefaultCategorySeed {
  const DefaultCategorySeed({
    required this.id,
    required this.name,
    required this.colour,
    required this.sortOrder,
  });

  final String id;
  final String name;
  final int colour;
  final int sortOrder;
}

const List<DefaultCategorySeed> kDefaultCategories = <DefaultCategorySeed>[
  DefaultCategorySeed(
    id: 'cat_study',
    name: 'Study',
    colour: 0xFF4B6CB7,
    sortOrder: 0,
  ),
  DefaultCategorySeed(
    id: 'cat_work',
    name: 'Work',
    colour: 0xFFD3432B,
    sortOrder: 1,
  ),
  DefaultCategorySeed(
    id: 'cat_personal',
    name: 'Personal',
    colour: 0xFF7C5CBF,
    sortOrder: 2,
  ),
  DefaultCategorySeed(
    id: 'cat_fitness',
    name: 'Fitness',
    colour: 0xFF2E8B57,
    sortOrder: 3,
  ),
  DefaultCategorySeed(
    id: 'cat_health',
    name: 'Health',
    colour: 0xFF0D9488,
    sortOrder: 4,
  ),
  DefaultCategorySeed(
    id: 'cat_other',
    name: 'Other',
    colour: 0xFF7B8794,
    sortOrder: 5,
  ),
];

/// Idempotently seeds predefined task categories into SQLite.
Future<void> seedDefaultCategories(AppDatabase db, {int? createdAtMs}) async {
  final timestamp = createdAtMs ?? DateTime.now().toUtc().millisecondsSinceEpoch;
  await db.transaction(() async {
    for (final cat in kDefaultCategories) {
      await db.into(db.categories).insert(
            CategoriesCompanion.insert(
              id: cat.id,
              name: cat.name,
              colour: cat.colour,
              isDefault: const Value(true),
              sortOrder: Value(cat.sortOrder),
              createdAt: timestamp,
            ),
            mode: InsertMode.insertOrIgnore,
          );
    }
  });
}
