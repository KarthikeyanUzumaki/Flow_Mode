# Flow Mode — Architecture Specification

## 1. Architectural Principles

Flow Mode follows an **offline-first, feature-based architecture** separating UI widgets, Riverpod state controllers, domain engines, Drift persistence repositories, and native Android platform services.

- **Single Source of Truth:** Local SQLite via Drift is the authoritative long-term store for tasks, occurrences, goals, focus sessions, and historical activity records.
- **Strict Offline Operation:** Zero required network calls, accounts, cloud dependencies, or remote font fetches (`Inter` static TTF weights are bundled in `assets/fonts/`).
- **UI & Logic Separation:** Screens and shared widgets contain no raw SQL or timer math; they subscribe to typed Riverpod providers (`StreamProvider` / `AsyncNotifier`) and dispatch commands to repositories and services.

---

## 2. Directory Structure

```text
lib/
  main.dart
  app/
    app.dart                  # ProviderScope, ThemeMode binding, app lifecycle hooks
    router.dart               # GoRouter + 4-tab StatefulShellRoute + /focus deep link
    theme/                    # Light/Dark ThemeData, AppColors ThemeExtension, Inter typography, tokens
    constants/                # Semantic enums, default thresholds, channel names
  core/
    database/
      app_database.dart       # Drift database, PRAGMA foreign_keys = ON, migrations, indexes
      database_providers.dart # Riverpod AppDatabase provider with clean dispose
      tables/
        categories_table.dart # Categories table
        tasks_table.dart      # RecurrenceRules, Tasks, TaskOccurrences, Reminders
        focus_tables.dart     # FocusSessions, FocusPauses
        analytics_tables.dart # DailyGoals, ActivityRecords, ReconciledWidgetEvents, AppPreferences
      daos/
        category_dao.dart     # Category queries & case-insensitive lookup
        task_dao.dart         # Task, occurrence, rule, reminder & historical queries
        focus_dao.dart        # Active/paused/historical focus session DAO
        activity_dao.dart     # Activity record & contribution range queries
      seed.dart               # Idempotent seeding of 6 default categories
    models/
      recurrence_models.dart  # RecurrenceType, CustomRecurrenceUnit, RecurrenceRuleSpec
    services/
      focus_bridge_service.dart   # (Phase 5) MethodChannel + EventChannel + journal reconciliation
      notification_service.dart   # (Phase 4) Local task reminder scheduling
      recurrence_engine.dart      # Deterministic bounded recurrence expansion
      backup_service.dart         # (Phase 7) Offline JSON backup/restore & CSV export
    utils/
      date_time_utils.dart    # YYYY-MM-DD local calendar day helpers & DST-safe arithmetic
  features/
    today/                    # data / domain / presentation
    tasks/
      domain/task_models.dart # Unified TaskItem, statuses, buckets, TaskFilter, exceptions
      data/
        category_repository.dart
        task_repository.dart  # Transactional CRUD, 90-day rolling horizon + lazy expansion
    calendar/                 # data / domain / presentation (monthly grid + sweep-line timeline)
    focus/                    # data / domain / presentation (stopwatch & pomodoro engine)
    progress/
      data/activity_repository.dart # Independent contribution & historical activity access
    settings/                 # data / domain / presentation (theme, goals, thresholds, backup)
  shared/
    widgets/                  # Reusable cards, priority dots, badges, dialogs, empty states

android/app/src/main/kotlin/com/flowmode/flow_mode/
  MainActivity.kt             # Registers FocusBridgePlugin & handles deep-link extras
  focus/
    FocusSessionStore.kt      # SharedPreferences state + boot-identity + durable event journal
    FocusTimerService.kt      # Policy-compliant foreground service (specialUse, running-only)
    FocusWidgetProvider.kt    # Native AppWidgetProvider + RemoteViews + Chronometer
    FocusActionReceiver.kt    # Handles widget/notification Start, Pause, Resume, Stop intents
    BootCompletedReceiver.kt  # Interrupted-session recovery & widget refresh (never launches FGS)
```

---

## 3. Navigation Architecture

`go_router` manages a 4-destination `StatefulShellRoute.indexedStack` preserving scroll and filter state across primary sections:

1. **`/today` (Today):** Greeting header, date, reminder indicator, daily goals card, 3 overview cards (Completed, In Progress, High Priority), scoped Today / Tomorrow / Pending lists, quick-add sheet, and Focus launch CTA.
2. **`/tasks` (Tasks):** Categorized organizer (`Today`, `Tomorrow`, `Upcoming`, `Pending`, `Completed`), multi-facet filters (Priority, Category, Date, Status), full-text search, custom category management, and direct access to **Monthly Calendar** (`/tasks/calendar`) and **Daily/Weekly Vertical Timeline** (`/tasks/timeline`).
3. **`/progress` (Progress):** Task completion analytics, independent recurring-task analytics, focus analytics (`fl_chart`), and the full-year **Productivity Contribution Heatmap** (`Tasks`, `Focus`, `Combined Activity`).
4. **`/settings` (Settings):** Theme (`Light`, `Dark`, `System`), daily goals, default timer mode, Pomodoro durations, notification/reminder preferences, week-start preference, heatmap thresholds, local JSON/CSV export & restore, and About Flow Mode.

**Focus Route (`/focus`):** Pushed above the shell bar as a distraction-free workspace reachable from Today, task cards, ongoing notification, or home-screen widget intents.

---

## 4. Design System

- **Primary Accent:** Terracotta Red `#D3432B`
- **Light Theme:** Background `#F5F5F3`, Surface `#FFFFFF`, Text Primary `#202020`, Text Secondary `#888888`, Divider `#EEEEEE`
- **Dark Theme:** Background `#151515`, Surface `#202020`, Text Primary `#F5F5F5`, Text Secondary `#A0A0A0`, Divider `#2C2C2C`
- **Contribution Heatmap Palette (Strictly Distinct from Terracotta):**
  - Light: Level 0 `#EBEDF0`, Level 1 `#9BE9A8`, Level 2 `#40C463`, Level 3 `#30A14E`, Level 4 `#216E39`
  - Dark: Level 0 `#1E2328`, Level 1 `#0E4429`, Level 2 `#006D32`, Level 3 `#26A641`, Level 4 `#39D353`
- **Typography:** Bundled static `Inter` weights (`Regular 400`, `Medium 500`, `SemiBold 600`, `Bold 700`).

---

## 5. Focus Timer Reliability & Boot-Aware Timing

Relying solely on `System.currentTimeMillis()` is vulnerable to manual clock edits, NTP adjustments, and powered-off time inflation. Relying solely on `SystemClock.elapsedRealtime()` fails across device reboots because `elapsedRealtime()` resets to `0` on power-on.

### Dual-Clock State Model (`FocusSessionStore`)

For each active session (`running` or `paused`), native storage persists:
- `sessionId` (UUID), `taskId`, `taskTitle`, `categoryId`, `sessionMode`, `phase`, `targetDurationSeconds`
- `status` (`running | paused`)
- `bootCount`: `Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, -1)` (monotonically incremented by Android on each reboot since API 24)
- `startedAtWallUtcMs`: initial UTC wall-clock timestamp when session started
- `segmentStartElapsedMs`: `SystemClock.elapsedRealtime()` when the current `running` segment began
- `accumulatedFocusedBeforeSegmentMs`: exact sum of focused milliseconds from all prior segments/pauses
- `lastKnownElapsedMs` & `lastKnownWallUtcMs`: monotonic and wall-clock checkpoint written on start, pause, resume, lifecycle transitions, and periodic service checkpoints (every 30 seconds while running)

### Invariants & Edge Cases

1. **Active Boot Elapsed Calculation (`currentBootCount == storedBootCount` AND `currentElapsed >= segmentStartElapsedMs`):**
   - `totalFocusedMs = accumulatedFocusedBeforeSegmentMs + (SystemClock.elapsedRealtime() - segmentStartElapsedMs)`
   - Immune to manual wall-clock changes, NTP adjustments, and timezone changes.
   - Paused intervals are excluded because `accumulatedFocusedBeforeSegmentMs` freezes on `pause` and `segmentStartElapsedMs` resets on `resume`.
2. **Device Reboot Detection & Powered-Off Exclusion:**
   - Reboot is detected whenever `currentBootCount != storedBootCount` (primary) OR `SystemClock.elapsedRealtime() < lastKnownElapsedMs` (fallback if `BOOT_COUNT` is unavailable).
   - **Never count powered-off time as focus time.**
3. **Interrupted-Session Recovery Policy:**
   - **If `running` across a reboot:** `BootCompletedReceiver` (and `FocusBridgeService` startup guard) freezes the interrupted segment at the last persisted monotonic checkpoint:
     `checkpointDeltaMs = max(0, lastKnownElapsedMs - segmentStartElapsedMs)`
     `accumulatedFocusedBeforeSegmentMs += checkpointDeltaMs`
     and closes the segment at `lastKnownWallUtcMs`, recording a pause/interruption entry (`pausedAt = lastKnownWallUtcMs`, reason `device_reboot`) and transitioning the session to **`paused`**.
   - **If already `paused` across a reboot:** preserve `accumulatedFocusedBeforeSegmentMs` unchanged and update `bootCount` to the current boot so resuming starts a fresh monotonic segment.
   - The app and widget display a clear recovery banner/status (*"Session paused after device restart — Resume or Finish"*).
4. **Wall-Clock / Timezone Adjustments & Midnight Boundaries:**
   - `ACTION_TIME_CHANGED` and `ACTION_TIMEZONE_CHANGED` trigger notification/widget display refreshes without altering monotonic elapsed duration.
   - Per-day focus analytics split non-paused session intervals across local calendar day boundaries `[00:00, 24:00)` using each checkpoint's local offset.

---

## 6. Android Foreground Service Policy & Architecture

### Re-Evaluation of `specialUse` vs. Alternatives (Android 14+ / 15+ / 16 & Google Play)

Android 14 (API 34+) requires every foreground service to declare a valid `android:foregroundServiceType`. Google Play strictly audits `specialUse` declarations and **does not automatically permit `specialUse`** for arbitrary timers.

| Candidate Type | Evaluation Against Flow Mode Requirements |
|---|---|
| `shortService` | Hard-capped (~3 minutes) by Android 14+. Incompatible with 25–120+ minute Pomodoro and open-ended Stopwatch sessions. |
| `dataSync` | Strictly intended for network transfers; subject to Android 15 6h/24h quota timeouts and Play rejection when used for local timers. |
| `health` / `mediaPlayback` | Reserved for workout/sensor tracking or continuous media playback. Declaring them without matching features violates Play policy. |
| Pure `AlarmManager` + Notification (no FGS) | Sufficient for fixed-duration countdown expiry alerts, **but** Flow Mode requires an open-ended Stopwatch mode, interactive live notification controls (`Pause`/`Resume`/`Finish`), and periodic monotonic checkpointing across long sessions. |
| **`specialUse` (Running-Only, User-Initiated)** | **Selected** with strict scoping: `FocusTimerService` runs **only** while a focus session is actively `running`, triggered exclusively by explicit user interaction. |

### Required Declarations, Permissions & Play Console Compliance

- **Manifest Permissions:**
  - `android.permission.FOREGROUND_SERVICE`
  - `android.permission.FOREGROUND_SERVICE_SPECIAL_USE`
  - `android.permission.POST_NOTIFICATIONS` (Android 13+ runtime permission; graceful degradation if denied)
  - `android.permission.RECEIVE_BOOT_COMPLETED` (strictly for widget refresh & interrupted-session state recovery—never for launching an FGS)
  - Optional `android.permission.SCHEDULE_EXACT_ALARM` (fallback-safe `AlarmManager` usage for Pomodoro phase boundary alerts)
- **Service Declaration:**
  - `<service android:name=".focus.FocusTimerService" android:foregroundServiceType="specialUse" android:exported="false">`
  - Mandatory `<property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE" android:value="User-initiated focus stopwatch and Pomodoro session timer with ongoing notification pause/stop controls and monotonic state checkpointing." />`
- **Google Play Console Readiness:**
  - Requires completing **App Content -> Foreground service permissions** (`specialUse`), explaining why standard types do not apply, user impact if interrupted, and providing an unlisted demo video showing the user tapping Start -> minimizing app -> interacting with the ongoing notification.

### Android 14+ & Android 15+ Restrictions Enforced

1. **Zero Background / Boot FGS Launches:** Android 12+ throws `ForegroundServiceStartNotAllowedException` from background starts, and Android 15+ strictly enforces `BOOT_COMPLETED` FGS bans. `BootCompletedReceiver` **never** calls `startForegroundService`; it updates `FocusSessionStore` to `paused`, refreshes the AppWidget `RemoteViews`, and posts a standard non-FGS notification with a user-tap `Resume` action.
2. **Stop FGS Immediately on Pause:** Pausing a session immediately stops `FocusTimerService` (`stopForeground` + `stopSelf()`) and switches to a lightweight non-FGS paused notification via `NotificationManager`, conserving battery and minimizing active FGS footprint.
3. **System-Managed Notification Chronometer (Zero 1s Tick Loops):**
   - `FocusTimerService` configures `NotificationCompat.Builder.setUsesChronometer(true)` so `SystemUI` renders live ticks without waking the service every second.
   - *Clock distinction:* `Notification.Builder.setWhen(...)` requires **UTC wall-clock milliseconds** (`System.currentTimeMillis() - currentFocusedMs` for count-up, or `System.currentTimeMillis() + remainingMs` with `setChronometerCountDown(true)` for Pomodoro countdown), whereas `RemoteViews.setChronometer(...)` uses `SystemClock.elapsedRealtime()`.

---

## 7. Android Home-Screen Focus Widget & Flutter Bridge

### Widget Implementation

- **Native Kotlin `AppWidgetProvider` + `RemoteViews`:**
  - **Idle State:** Flow Mode header, selected/current task title, today's accumulated focus time, **Start Focus** action.
  - **Running State:** Active task title, live `Chronometer` (`setChronometer` / API 24+ `setChronometerCountDown` using `SystemClock.elapsedRealtime()`), today's total focus time, **Pause** and **Stop** actions.
  - **Paused State:** Frozen elapsed time (`TextView` / stopped `Chronometer`), **Resume** and **Stop** actions.
- **No 1-Second `AppWidgetManager` Refreshes:** Launcher `AppWidgetHost` drives `Chronometer` ticks natively on `SystemClock.elapsedRealtime()`. Widget refreshes occur only on state transitions (Start/Pause/Resume/Stop), midnight rollover (`ACTION_DATE_CHANGED`), or reboot (`BOOT_COMPLETED`).

### Bidirectional Synchronization & Journal Reconciliation

Because widget buttons (`PendingIntent` -> `FocusActionReceiver`) must work even when the Flutter process is terminated:

1. **Flutter -> Native (`MethodChannel: com.flowmode.app/focus_bridge`):**
   - Flutter pushes session state changes (`start`, `pause`, `resume`, `finish`, `discard`) and idle widget metadata (`selectedTaskId`, `selectedTaskTitle`, `todayCompletedSeconds`, `defaultTimerMode`, `defaultTargetSeconds`) to `FocusSessionStore`, which immediately updates `FocusTimerService` and all widget `RemoteViews`.
2. **Native -> Flutter (`EventChannel: com.flowmode.app/focus_events` + Durable Outbox):**
   - Every widget/notification action updates `FocusSessionStore` immediately with monotonic/UTC timestamps and appends an ordered, sequence-numbered `JournalEvent` (`seq`, `eventId`, `sessionId`, `type`, `wallUtcMs`, `elapsedMs`, `bootCount`, `taskId`, `taskTitleSnapshot`, `categoryIdSnapshot`, `mode`, `targetDurationSeconds`) to `pendingJournalEvents`.
   - If Flutter is alive, `EventChannel` streams the event immediately.
   - If Flutter was terminated, on app launch/resume `FocusBridgeService.reconcilePendingEvents()` reads `pendingJournalEvents`, applies all unacknowledged transitions inside a single Drift SQLite transaction (`focus_sessions`, `focus_pauses`, `activity_records`) idempotently (keyed by `eventId` / `sessionId`), and acknowledges the processed sequence watermark back to Kotlin.
   - Separating Kotlin `SharedPreferences` from Drift SQLite completely prevents cross-process SQLite `SQLITE_BUSY` locking and keeps Drift streams authoritative.

---

## 8. Android SDK Configuration

- `compileSdk = 36`
- `targetSdk = 36` (verified supported by Flutter `3.47.9` and Android SDK `36.1.0`)
- `minSdk = 26` (Android 8.0 Oreo: guarantees native `Chronometer` countdown, Notification Channels, and `AdaptiveIcon` without legacy workarounds)
