# Flow Mode

An offline-first personal productivity Android application built with **Flutter**, **Riverpod**, **Drift (SQLite)**, and native **Kotlin** Android integrations.

**Core philosophy:** `PLAN -> FOCUS -> COMPLETE -> TRACK -> IMPROVE`

## Key Capabilities

- **Today Dashboard:** Time-aware greeting, bento-style Daily Progress summary (High Priority quick list, Completed, In Progress), configurable Daily Focus Goal tracker, scoped Today / Tomorrow / Pending task lists, and one-tap Focus launch.
- **Branded Opening Splash Screen:** Cold-launch animated splash (`AnimatedSplashScreen`) featuring the Flow Mode logo, circular progress arc, **Flow Mode** title, and `"Make time flow."` tagline in Inter, matched to Light (`#F5F5F3`) / Dark (`#151515`) native launch backgrounds with reduced-motion support.
- **Task Management & Recurring Engine:** One-off and recurring tasks (`daily`, `selected weekdays`, `weekly`, `monthly`, `custom`) with `TaskOccurrences` as the sole completion/skip source of truth, custom categories, priority & date filters, live search, swipe actions, and soft-delete history preservation.
- **Monthly Calendar & Vertical Timeline:** Full month grid with open/completed/overdue indicators, leap-year support, Monday/Sunday week-start preference, 24-hour daily timeline and 7-day weekly timeline with overlap lane layout, duration blocks, and tap-slot creation.
- **Android Reminders & Recovery:** Timezone- and DST-aware notification scheduling (`flutter_local_notifications` + native `device_timezone` channel), deterministic FNV-1a IDs, 30-day rolling recurring alarms, Android 13+ notification & Android 14+ `SCHEDULE_EXACT_ALARM` inexact fallback, deep-linking to `TaskDetailSheet`, and `ReminderRecoveryReceiver` across `BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, and permission grant broadcasts.
- **Focus Mode, Foreground Service & Home-Screen Widget:** Distraction-free Focus Mode (`Stopwatch`, `Pomodoro 25/5`, `Pomodoro 50/10`, and persisted `Custom Pomodoro`), optional task linking with snapshot titles, `SystemClock.elapsedRealtime()` + `BOOT_COUNT` reboot-safe timing, running-only `specialUse` `FocusTimerService` with SystemUI `Chronometer`, interactive Kotlin `AppWidgetProvider` synced via `com.flowmode.app/focus_bridge`, and idempotent outbox journal reconciliation.
- **Progress Analytics & Contribution Heatmap:** Unified Overview card, scrollable 52/53-week GitHub-style green Contribution Heatmap (`Tasks`, `Focus`, `Combined` modes), `< Year >` navigation, day detail inspection sheet, recurring consistency scoring, category breakdown, 8-week completion bar chart, and 14-day focus trend.
- **Offline Data Backup, Restore & CSV Export:** Complete schema-versioned JSON snapshots of all 11 SQLite tables, strict pre-transaction integrity/duplicate-ID/version validation, atomic full-replacement restore with reminder & widget reconciliation, and RFC 4180 UTF-8 CSV exports (Tasks History, Focus Sessions, Daily Productivity Summary) saved or shared via native Android Storage Access Framework (`ACTION_CREATE_DOCUMENT` / `ACTION_OPEN_DOCUMENT`) and `FileProvider`.

## Tech Stack & Android Configuration

- **Flutter / Dart:** Flutter `3.47.9` / Dart `3.13.7`
- **State Management:** `flutter_riverpod` (`3.x`)
- **Local Persistence:** `drift` + SQLite (`drift_flutter`)
- **Navigation:** `go_router` (`StatefulShellRoute` 4-tab shell + `/focus`)
- **Notifications:** `flutter_local_notifications` + `timezone` (`latest_all`)
- **Android SDK:** `compileSdk 36`, `targetSdk 36`, `minSdk 26`, Java 17 + core library desugaring

## Project Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — System architecture, state synchronization, focus timer reliability, Android Foreground Service policy analysis, and widget bridge.
- [DATABASE_SCHEMA.md](DATABASE_SCHEMA.md) — Drift/SQLite relational schema, constraints, recurring occurrence invariants, and historical data retention.
- [DEVELOPMENT_PROGRESS.md](DEVELOPMENT_PROGRESS.md) — Phase-by-phase build log and verification status (Phases 1–8).

## Build & Verify

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release
```

> **Release signing note:** `android/app/build.gradle.kts` currently configures `signingConfig = signingConfigs.getByName("debug")` for `release` builds so local `flutter build apk --release` artifacts install directly during verification. Replace with a keystore (`key.properties`) before Play Store publication.
