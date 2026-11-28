import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Injectable wall-clock provider for deterministic tests and timezone-safe date logic.
final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);
