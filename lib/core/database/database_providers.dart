import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_database.dart';

/// Application-wide singleton Drift SQLite database provider.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});
