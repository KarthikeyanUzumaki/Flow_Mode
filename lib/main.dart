import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'core/services/google_tasks_sync_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Schedule background sync initialization after the first frame paints so
  // cold startup stays completely non-blocking.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(GoogleTasksWorkmanager.initializeAndSchedule());
  });

  runApp(const ProviderScope(child: FlowModeApp()));
}
