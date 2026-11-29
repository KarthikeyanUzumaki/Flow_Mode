import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../core/utils/date_time_utils.dart';

/// Supported ranking categories in the Squad Leaderboard.
enum ScoreboardCategory {
  tasksCompleted('Tasks Completed', 'Tasks'),
  focusHours('Focus Hours', 'Focus'),
  overallPerformance('Overall Performance', 'Overall');

  const ScoreboardCategory(this.label, this.shortLabel);
  final String label;
  final String shortLabel;
}

/// Named friend squad metadata with a unique 7-character invite code.
@immutable
class SquadInfo {
  const SquadInfo({
    required this.code,
    required this.name,
    this.createdByUserId,
    this.leaderUid,
    this.memberCount = 1,
    this.createdAtMs,
    this.kickedMemberIds = const <String>[],
  });

  final String code;
  final String name;
  final String? createdByUserId;
  final String? leaderUid;
  final int memberCount;
  final int? createdAtMs;
  final List<String> kickedMemberIds;

  String? get effectiveLeaderUid => leaderUid ?? createdByUserId;

  bool isMemberKicked({required String memberKey, String? email}) {
    if (kickedMemberIds.isEmpty) return false;
    if (kickedMemberIds.contains(memberKey)) return true;
    final normalizedEmail = email?.trim().toLowerCase();
    if (normalizedEmail != null && normalizedEmail.isNotEmpty) {
      return kickedMemberIds.any(
        (id) => id.trim().toLowerCase() == normalizedEmail,
      );
    }
    return false;
  }

  SquadInfo copyWith({
    String? code,
    String? name,
    String? createdByUserId,
    String? leaderUid,
    int? memberCount,
    int? createdAtMs,
    List<String>? kickedMemberIds,
  }) {
    return SquadInfo(
      code: code ?? this.code,
      name: name ?? this.name,
      createdByUserId: createdByUserId ?? this.createdByUserId,
      leaderUid: leaderUid ?? this.leaderUid,
      memberCount: memberCount ?? this.memberCount,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      kickedMemberIds: kickedMemberIds ?? this.kickedMemberIds,
    );
  }

  Map<String, dynamic> toJson() {
    final resolvedLeader = effectiveLeaderUid;
    return <String, dynamic>{
      'code': code,
      'name': name,
      if (resolvedLeader != null) ...<String, dynamic>{
        'leaderUid': resolvedLeader,
        'createdBy': resolvedLeader,
        'createdByUserId': createdByUserId ?? resolvedLeader,
      },
      'memberCount': memberCount,
      if (createdAtMs != null) 'createdAtMs': createdAtMs,
      if (kickedMemberIds.isNotEmpty) 'kickedMemberIds': kickedMemberIds,
    };
  }

  factory SquadInfo.fromJson(Map<String, dynamic> json) {
    final code =
        ScoreboardCalculator.normalizeSquadCode(json['code'] as String?) ??
            (json['code'] as String? ?? '').trim().toUpperCase();
    final name = (json['name'] as String?)?.trim() ?? '';
    final creator =
        (json['createdByUserId'] ?? json['createdBy']) as String?;
    final leader =
        (json['leaderUid'] ?? json['createdBy'] ?? json['createdByUserId'])
            as String?;
    final rawKicked = json['kickedMemberIds'];
    final parsedKicked = rawKicked is List
        ? rawKicked.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return SquadInfo(
      code: code,
      name: name.isEmpty ? 'Squad $code' : name,
      createdByUserId: creator,
      leaderUid: leader,
      memberCount: (json['memberCount'] as num?)?.toInt() ?? 1,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt(),
      kickedMemberIds: List<String>.unmodifiable(parsedKicked),
    );
  }
}

/// Aggregated productivity metrics for a single user on the scoreboard.
@immutable
class ScoreboardEntry {
  const ScoreboardEntry({
    required this.uid,
    required this.displayName,
    this.email,
    this.photoUrl,
    required this.tasksCompleted,
    required this.focusMinutes,
    required this.currentStreakDays,
    required this.completionRatePercent,
    required this.overallScore,
    this.squadCodes = const <String>[],
    this.activeSquadCode,
    this.activeSquadName,
    this.role = 'member',
    required this.updatedAtMs,
    this.isCurrentUser = false,
  });

  final String uid;
  final String displayName;
  final String? email;
  final String? photoUrl;
  final int tasksCompleted;
  final int focusMinutes;
  final int currentStreakDays;
  final double completionRatePercent;
  final int overallScore;
  final List<String> squadCodes;
  final String? activeSquadCode;
  final String? activeSquadName;
  final String role;
  final int updatedAtMs;
  final bool isCurrentUser;

  bool get isLeader => role == 'leader';

  String? get squadCode =>
      activeSquadCode ?? (squadCodes.isNotEmpty ? squadCodes.first : null);

  String? get squadName => activeSquadName;

  bool belongsToSquad(String normalizedCode) {
    if (squadCodes.any(
      (c) => ScoreboardCalculator.normalizeSquadCode(c) == normalizedCode,
    )) {
      return true;
    }
    return ScoreboardCalculator.normalizeSquadCode(activeSquadCode) ==
        normalizedCode;
  }

  double get focusHours => focusMinutes / 60.0;

  String get formattedFocusDuration =>
      ScoreboardCalculator.formatFocusDuration(focusMinutes);

  String get initials {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return 'FM';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.substring(0, math.min(2, parts.first.length)).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  num metricFor(ScoreboardCategory category) {
    return switch (category) {
      ScoreboardCategory.tasksCompleted => tasksCompleted,
      ScoreboardCategory.focusHours => focusMinutes,
      ScoreboardCategory.overallPerformance => overallScore,
    };
  }

  String formattedMetricFor(ScoreboardCategory category) {
    return switch (category) {
      ScoreboardCategory.tasksCompleted => '$tasksCompleted',
      ScoreboardCategory.focusHours => formattedFocusDuration,
      ScoreboardCategory.overallPerformance => '$overallScore',
    };
  }

  String secondaryLabelFor(ScoreboardCategory category) {
    return switch (category) {
      ScoreboardCategory.tasksCompleted =>
        '$currentStreakDays${currentStreakDays == 1 ? 'd' : 'd'} streak',
      ScoreboardCategory.focusHours =>
        '${completionRatePercent.round()}% done',
      ScoreboardCategory.overallPerformance =>
        '$tasksCompleted tasks \u00B7 $formattedFocusDuration',
    };
  }

  ScoreboardEntry copyWith({
    String? uid,
    String? displayName,
    String? email,
    String? photoUrl,
    int? tasksCompleted,
    int? focusMinutes,
    int? currentStreakDays,
    double? completionRatePercent,
    int? overallScore,
    List<String>? squadCodes,
    String? activeSquadCode,
    String? activeSquadName,
    String? role,
    int? updatedAtMs,
    bool? isCurrentUser,
  }) {
    return ScoreboardEntry(
      uid: uid ?? this.uid,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      photoUrl: photoUrl ?? this.photoUrl,
      tasksCompleted: tasksCompleted ?? this.tasksCompleted,
      focusMinutes: focusMinutes ?? this.focusMinutes,
      currentStreakDays: currentStreakDays ?? this.currentStreakDays,
      completionRatePercent:
          completionRatePercent ?? this.completionRatePercent,
      overallScore: overallScore ?? this.overallScore,
      squadCodes: squadCodes ?? this.squadCodes,
      activeSquadCode: activeSquadCode ?? this.activeSquadCode,
      activeSquadName: activeSquadName ?? this.activeSquadName,
      role: role ?? this.role,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      isCurrentUser: isCurrentUser ?? this.isCurrentUser,
    );
  }

  Map<String, dynamic> toJson() {
    final normalizedCodes = <String>[];
    for (final raw in squadCodes) {
      final norm = ScoreboardCalculator.normalizeSquadCode(raw);
      if (norm != null && !normalizedCodes.contains(norm)) {
        normalizedCodes.add(norm);
      }
    }
    final activeCode = ScoreboardCalculator.normalizeSquadCode(activeSquadCode);
    if (activeCode != null && !normalizedCodes.contains(activeCode)) {
      normalizedCodes.add(activeCode);
    }

    return <String, dynamic>{
      'uid': uid,
      'displayName': displayName,
      if (email != null) 'email': email,
      if (photoUrl != null) 'photoUrl': photoUrl,
      'tasksCompleted': tasksCompleted,
      'focusMinutes': focusMinutes,
      'currentStreakDays': currentStreakDays,
      'streak': currentStreakDays,
      'completionRatePercent': completionRatePercent,
      'overallScore': overallScore,
      if (normalizedCodes.isNotEmpty) 'squadCodes': normalizedCodes,
      if (activeCode != null) ...<String, dynamic>{
        'activeSquadCode': activeCode,
        'squadCode': activeCode,
      },
      if (activeSquadName != null &&
          activeSquadName!.trim().isNotEmpty) ...<String, dynamic>{
        'activeSquadName': activeSquadName!.trim(),
        'squadName': activeSquadName!.trim(),
      },
      'role': role,
      'updatedAtMs': updatedAtMs,
    };
  }

  factory ScoreboardEntry.fromJson(
    Map<String, dynamic> json, {
    bool isCurrentUser = false,
  }) {
    final tasks = (json['tasksCompleted'] as num?)?.toInt() ?? 0;
    final focusMins = (json['focusMinutes'] as num?)?.toInt() ?? 0;
    final rate = (json['completionRatePercent'] as num?)?.toDouble() ?? 0.0;
    final computedScore = ScoreboardCalculator.computeOverallScore(
      tasksCompleted: tasks,
      focusMinutes: focusMins,
      completionRatePercent: rate,
    );

    final parsedCodes = <String>[];
    final rawCodes = json['squadCodes'];
    if (rawCodes is List) {
      for (final item in rawCodes) {
        final norm = ScoreboardCalculator.normalizeSquadCode(item?.toString());
        if (norm != null && !parsedCodes.contains(norm)) {
          parsedCodes.add(norm);
        }
      }
    }

    final parsedActiveCode = ScoreboardCalculator.normalizeSquadCode(
      (json['activeSquadCode'] ?? json['squadCode']) as String?,
    );
    if (parsedActiveCode != null && !parsedCodes.contains(parsedActiveCode)) {
      parsedCodes.add(parsedActiveCode);
    }

    final rawActiveName =
        ((json['activeSquadName'] ?? json['squadName']) as String?)?.trim();

    return ScoreboardEntry(
      uid: (json['uid'] as String?) ?? '',
      displayName: (json['displayName'] as String?)?.trim().isNotEmpty == true
          ? (json['displayName'] as String).trim()
          : 'Flow Mode User',
      email: json['email'] as String?,
      photoUrl: (json['photoUrl'] as String?)?.trim().isNotEmpty == true
          ? (json['photoUrl'] as String).trim()
          : null,
      tasksCompleted: tasks,
      focusMinutes: focusMins,
      currentStreakDays:
          ((json['currentStreakDays'] ?? json['streak']) as num?)?.toInt() ?? 0,
      completionRatePercent: rate,
      overallScore: (json['overallScore'] as num?)?.toInt() ?? computedScore,
      squadCodes: List<String>.unmodifiable(parsedCodes),
      activeSquadCode: parsedActiveCode,
      activeSquadName:
          rawActiveName != null && rawActiveName.isNotEmpty ? rawActiveName : null,
      role: (json['role'] as String?)?.trim().isNotEmpty == true
          ? (json['role'] as String).trim()
          : 'member',
      updatedAtMs: _parseUpdatedAtMs(json),
      isCurrentUser: isCurrentUser,
    );
  }

  static int _parseUpdatedAtMs(Map<String, dynamic> json) {
    final direct = json['updatedAtMs'];
    if (direct is num) return direct.toInt();
    final updatedAt = json['updatedAt'];
    if (updatedAt is num) return updatedAt.toInt();
    if (updatedAt is String) {
      final parsed = DateTime.tryParse(updatedAt);
      if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
    }
    if (updatedAt != null) {
      try {
        final dynamic ts = updatedAt;
        final date = ts.toDate() as DateTime;
        return date.toUtc().millisecondsSinceEpoch;
      } catch (_) {}
    }
    return 0;
  }
}

/// Complete dashboard state rendered by [ScoreboardScreen].
@immutable
class ScoreboardDashboardData {
  const ScoreboardDashboardData({
    required this.currentUserEntry,
    required this.rankedEntries,
    required this.currentUserRank,
    this.joinedSquads = const <SquadInfo>[],
    this.squadCode,
    this.activeSquad,
    required this.isOfflineOrCached,
    required this.isSignedIn,
    this.syncError,
    this.kickedFromSquadName,
  });

  final ScoreboardEntry currentUserEntry;
  final List<ScoreboardEntry> rankedEntries;
  final int currentUserRank;
  final List<SquadInfo> joinedSquads;
  final String? squadCode;
  final SquadInfo? activeSquad;
  final bool isOfflineOrCached;
  final bool isSignedIn;
  final String? syncError;
  final String? kickedFromSquadName;
}

/// Pure calculations for Flow Mode Scoreboard metrics and leaderboard ranking.
abstract final class ScoreboardCalculator {
  /// Composite performance formula:
  /// `(tasksCompleted * 10) + (focusHours * 25).round() + (completionRatePercent * 2).round()`
  static int computeOverallScore({
    required int tasksCompleted,
    required int focusMinutes,
    required double completionRatePercent,
  }) {
    final focusHours = focusMinutes / 60.0;
    return (tasksCompleted * 10) +
        (focusHours * 25).round() +
        (completionRatePercent * 2).round();
  }

  /// Formats minutes into compact `Xh Ym` representation.
  static String formatFocusDuration(int minutes) {
    final clamped = math.max(0, minutes);
    final h = clamped ~/ 60;
    final m = clamped % 60;
    return '${h}h ${m}m';
  }

  /// Counts consecutive active local calendar dates ending on [todayKey] or
  /// yesterday (`todayKey - 1 day`).
  static int computeCurrentStreak(
    Set<String> activeDateKeys,
    String todayKey,
  ) {
    if (activeDateKeys.isEmpty) return 0;
    var cursor = todayKey;
    if (!activeDateKeys.contains(cursor)) {
      cursor = DateTimeUtils.addCalendarDays(todayKey, -1);
      if (!activeDateKeys.contains(cursor)) {
        return 0;
      }
    }

    var streak = 0;
    while (activeDateKeys.contains(cursor)) {
      streak++;
      cursor = DateTimeUtils.addCalendarDays(cursor, -1);
    }
    return streak;
  }

  static const String squadCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  /// Generates a unique-style 7-character uppercase alphanumeric squad code
  /// excluding visually ambiguous characters (`0`, `O`, `1`, `I`).
  static String generateSevenCharSquadCode([math.Random? random]) {
    final rng = random ?? math.Random.secure();
    return List<String>.generate(
      7,
      (_) => squadCodeAlphabet[rng.nextInt(squadCodeAlphabet.length)],
      growable: false,
    ).join();
  }

  /// Validates and normalizes a 7-character alphanumeric squad code.
  static String? normalizeSquadCode(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (cleaned.length != 7) return null;
    return cleaned;
  }

  /// Filters and sorts squad members by `focusMinutes` descending, then
  /// `tasksCompleted` descending (or by an optional explicit [category]).
  static List<ScoreboardEntry> rankEntries({
    required List<ScoreboardEntry> entries,
    ScoreboardCategory category = ScoreboardCategory.focusHours,
    String? squadCode,
  }) {
    final normalizedSquad = normalizeSquadCode(squadCode);
    final filtered = entries
        .where(
          (e) =>
              e.isCurrentUser ||
              normalizedSquad == null ||
              e.belongsToSquad(normalizedSquad) ||
              e.squadCodes.isEmpty,
        )
        .toList(growable: true);

    filtered.sort((a, b) {
      if (category == ScoreboardCategory.focusHours) {
        final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
        if (focusCmp != 0) return focusCmp;
        final tasksCmp = b.tasksCompleted.compareTo(a.tasksCompleted);
        if (tasksCmp != 0) return tasksCmp;
      } else {
        final primaryCmp = b.metricFor(category).compareTo(a.metricFor(category));
        if (primaryCmp != 0) return primaryCmp;
        final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
        if (focusCmp != 0) return focusCmp;
        final tasksCmp = b.tasksCompleted.compareTo(a.tasksCompleted);
        if (tasksCmp != 0) return tasksCmp;
      }
      if (a.isCurrentUser != b.isCurrentUser) {
        return a.isCurrentUser ? -1 : 1;
      }
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });

    return filtered;
  }
}
