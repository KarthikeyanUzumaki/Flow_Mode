import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/google_auth_service.dart';
import 'app_database.dart';

/// Watches the active account namespace (`acct_<id>` or `acct_offline_guest`).
final activeAccountKeyProvider = Provider<String>((ref) {
  final user = ref.watch(googleAuthProvider.select((s) => s.currentUser));
  return accountNamespaceKey(user);
});

/// Optional directory override used in tests for file-backed account DBs.
final databaseStorageDirectoryProvider = Provider<Directory?>((ref) => null);

/// Account-scoped Drift SQLite database provider that closes the prior
/// database instance cleanly whenever the signed-in account changes.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final accountKey = ref.watch(activeAccountKeyProvider);
  final storageDirectory = ref.watch(databaseStorageDirectoryProvider);
  final db = AppDatabase.forAccount(
    accountKey: accountKey,
    storageDirectoryOverride: storageDirectory,
  );
  ref.onDispose(() {
    // Allow cancelled Drift query streams a tick to unregister before closing.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 50), db.close));
  });
  return db;
});
