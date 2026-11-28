import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

@immutable
class BackupSaveOutcome {
  const BackupSaveOutcome({
    required this.saved,
    this.fileName,
  });

  final bool saved;
  final String? fileName;
}

@immutable
class BackupPickOutcome {
  const BackupPickOutcome({
    required this.picked,
    this.fileName,
    this.content,
  });

  final bool picked;
  final String? fileName;
  final String? content;
}

/// Platform abstraction over Android Storage Access Framework (SAF) & ShareSheet.
abstract class BackupFileClient {
  bool get isSupported;

  Future<BackupSaveOutcome> saveDocument({
    required String fileName,
    required String mimeType,
    required String content,
  });

  Future<BackupPickOutcome> pickDocument();

  Future<bool> shareFile({
    required String fileName,
    required String mimeType,
    required String content,
    String? subject,
  });
}

class MethodChannelBackupFileClient implements BackupFileClient {
  static const MethodChannel _channel =
      MethodChannel('com.flowmode.app/backup_files');

  @override
  bool get isSupported => !kIsWeb && Platform.isAndroid;

  @override
  Future<BackupSaveOutcome> saveDocument({
    required String fileName,
    required String mimeType,
    required String content,
  }) async {
    if (!isSupported) return const BackupSaveOutcome(saved: false);
    final res = await _channel.invokeMapMethod<String, dynamic>('saveDocument', {
      'fileName': fileName,
      'mimeType': mimeType,
      'content': content,
    });
    if (res == null || res['status'] != 'saved') {
      return const BackupSaveOutcome(saved: false);
    }
    return BackupSaveOutcome(
      saved: true,
      fileName: res['fileName'] as String?,
    );
  }

  @override
  Future<BackupPickOutcome> pickDocument() async {
    if (!isSupported) return const BackupPickOutcome(picked: false);
    final res = await _channel.invokeMapMethod<String, dynamic>('pickDocument');
    if (res == null || res['status'] != 'picked') {
      return const BackupPickOutcome(picked: false);
    }
    return BackupPickOutcome(
      picked: true,
      fileName: res['fileName'] as String?,
      content: res['content'] as String?,
    );
  }

  @override
  Future<bool> shareFile({
    required String fileName,
    required String mimeType,
    required String content,
    String? subject,
  }) async {
    if (!isSupported) return false;
    final ok = await _channel.invokeMethod<bool>('shareFile', {
      'fileName': fileName,
      'mimeType': mimeType,
      'content': content,
      'subject': subject,
    });
    return ok ?? false;
  }
}

class NoopBackupFileClient implements BackupFileClient {
  @override
  bool get isSupported => false;

  @override
  Future<BackupSaveOutcome> saveDocument({
    required String fileName,
    required String mimeType,
    required String content,
  }) async =>
      const BackupSaveOutcome(saved: false);

  @override
  Future<BackupPickOutcome> pickDocument() async =>
      const BackupPickOutcome(picked: false);

  @override
  Future<bool> shareFile({
    required String fileName,
    required String mimeType,
    required String content,
    String? subject,
  }) async =>
      false;
}

final backupFileClientProvider = Provider<BackupFileClient>((ref) {
  if (!kIsWeb && Platform.isAndroid) {
    return MethodChannelBackupFileClient();
  }
  return NoopBackupFileClient();
});
