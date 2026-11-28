# Flow Mode — Database Schema (Drift + SQLite)

All persistence runs locally via **Drift + SQLite** with `PRAGMA foreign_keys = ON` and transactional multi-table updates (`db.transaction`).

---

## 1. Core Consistency Rules

1. **Recurring vs. One-Off Completion Authority:**
   - **One-off tasks (`recurrence_rule_id IS NULL`):** `tasks.status` (`todo | in_progress | completed | archived`) and `tasks.completed_at` are the authoritative completion state. They do not create `task_occurrences` rows.
   - **Recurring tasks (`recurrence_rule_id IS NOT NULL`):** Parent `tasks` holds **only** the task definition and default configuration (`title`, `description`, default `due_time`, `priority`, `category_id`, `recurrence_rule_id`, and definition lifecycle `active | stopped | archived`). **`task_occurrences` is the sole source of truth** for individual occurrence states (`pending | in_progress | completed | skipped`, `completed_at`, `skipped_at`).
   - Enforced at the SQLite level with `CHECK` constraints so a recurring parent task can never carry a conflicting `'completed'` status or `completed_at` timestamp.
2. **Historical Data Survival:**
   - Deleting a task that has past completed states, completed occurrences, or linked focus sessions executes a **soft delete** (`tasks.deleted_at = nowUtcMs`) while purging only future `pending` occurrences and future `scheduled` reminders.
   - Editing a recurring task's title, priority, category, or recurrence rule applies only to future `pending` occurrences (`scheduled_date >= localToday`). Historical `completed` and `skipped` occurrences remain untouched.
   - `focus_sessions.task_id` uses `ON DELETE SET NULL` alongside snapshot columns (`task_title_snapshot`, `category_id_snapshot`).
   - `activity_records` preserves independent, immutable historical completion and focus records so contribution heatmap analytics never disappear when tasks are edited, rescheduled, or deleted.
3. **Date & Timezone Representation:**
   - **Calendar dates (`due_date`, `scheduled_date`, `local_date`, `date`):** ISO-8601 local calendar strings `YYYY-MM-DD`.
   - **Clock times (`due_time`, `scheduled_time`, `remind_time_minutes`):** integer minutes from midnight (`0..1439`), or `NULL` for all-day tasks.
   - **Historical instants (`created_at`, `updated_at`, `completed_at`, `skipped_at`, `started_at`, `ended_at`, `paused_at`, `resumed_at`, `occurred_at`):** UTC epoch milliseconds (`INTEGER`) paired with `local_date` / `utc_offset_minutes` where local calendar-day attribution is required.

---

## 2. Entity & Table Definitions

### 2.1 `categories`
| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `name` | `TEXT` | `NOT NULL`, `UNIQUE COLLATE NOCASE` |
| `colour` | `INTEGER` | `NOT NULL` (ARGB int) |
| `is_default` | `BOOLEAN` | `NOT NULL DEFAULT 0` (Study, Work, Personal, Fitness, Health, Other) |
| `sort_order` | `INTEGER` | `NOT NULL DEFAULT 0` |
| `created_at` | `INTEGER` | `NOT NULL` (UTC epoch ms) |

### 2.2 `recurrence_rules`
| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `task_id` | `TEXT` | `NOT NULL` (logical owner; indexed with `is_active`) |
| `recurrence_type` | `TEXT` | `NOT NULL CHECK (recurrence_type IN ('daily','weekdays','weekly','monthly','custom'))` |
| `recurrence_configuration` | `TEXT` | `NOT NULL` (JSON: interval, weekdays `[1..7]`, dayOfMonth, unit) |
| `start_date` | `TEXT` | `NOT NULL` (`YYYY-MM-DD`) |
| `end_date` | `TEXT` | `NULL` (`YYYY-MM-DD`, optional termination date) |
| `materialized_until` | `TEXT` | `NULL` (`YYYY-MM-DD`, contiguous rolling horizon watermark preventing resurrection of single-rescheduled occurrences) |
| `is_active` | `BOOLEAN` | `NOT NULL DEFAULT 1` (`0` stops future occurrence generation without altering past records) |
| `created_at` | `INTEGER` | `NOT NULL` |
| `updated_at` | `INTEGER` | `NOT NULL` |

### 2.3 `tasks`
| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `title` | `TEXT` | `NOT NULL CHECK (length(trim(title)) > 0)` |
| `description` | `TEXT` | `NOT NULL DEFAULT ''` |
| `due_date` | `TEXT` | `NULL` (`YYYY-MM-DD`; anchor date for one-off or start anchor for recurring) |
| `due_time` | `INTEGER` | `NULL CHECK (due_time IS NULL OR (due_time >= 0 AND due_time < 1440))` |
| `estimated_minutes` | `INTEGER` | `NULL CHECK (estimated_minutes IS NULL OR estimated_minutes > 0)` |
| `priority` | `TEXT` | `NOT NULL CHECK (priority IN ('high','medium','low'))` |
| `category_id` | `TEXT` | `NULL REFERENCES categories(id) ON DELETE SET NULL` |
| `status` | `TEXT` | `NOT NULL` (Non-recurring: `todo\|in_progress\|completed\|archived`; Recurring: `active\|stopped\|archived`) |
| `recurrence_rule_id` | `TEXT` | `NULL REFERENCES recurrence_rules(id) ON DELETE SET NULL` |
| `reminder_offset_minutes` | `INTEGER` | `NULL` (minutes before `due_time`, or default morning reminder) |
| `completed_at` | `INTEGER` | `NULL` (UTC epoch ms; strictly `NULL` when `recurrence_rule_id IS NOT NULL`) |
| `deleted_at` | `INTEGER` | `NULL` (UTC epoch ms soft-delete when historical data exists) |
| `created_at` | `INTEGER` | `NOT NULL` |
| `updated_at` | `INTEGER` | `NOT NULL` |

**Table Check Constraint (Single Completion Authority):**
```sql
CHECK (
  (recurrence_rule_id IS NULL AND status IN ('todo', 'in_progress', 'completed', 'archived'))
  OR
  (recurrence_rule_id IS NOT NULL AND status IN ('active', 'stopped', 'archived') AND completed_at IS NULL)
)
```
**Indexes:** `(deleted_at, due_date, status)`, `(category_id)`, `(priority, status)`.

### 2.4 `task_occurrences`
Sole source of truth for recurring task instances and completion/skip history.

| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `task_id` | `TEXT` | `NOT NULL REFERENCES tasks(id) ON DELETE RESTRICT` |
| `scheduled_date` | `TEXT` | `NOT NULL` (`YYYY-MM-DD`) |
| `scheduled_time` | `INTEGER` | `NULL CHECK (scheduled_time IS NULL OR (scheduled_time >= 0 AND scheduled_time < 1440))` |
| `status` | `TEXT` | `NOT NULL CHECK (status IN ('pending','in_progress','completed','skipped'))` |
| `completed_at` | `INTEGER` | `NULL` (UTC epoch ms) |
| `skipped_at` | `INTEGER` | `NULL` (UTC epoch ms) |
| `created_at` | `INTEGER` | `NOT NULL` |
| `updated_at` | `INTEGER` | `NOT NULL` |

**Constraints & Indexes:**
- **`UNIQUE(task_id, scheduled_date)`** — Guarantees zero duplicate recurring occurrences at the SQLite constraint level.
- Index on `(scheduled_date, status)` and `(task_id, status, scheduled_date)`.

### 2.5 `reminders`
Supports reminder scheduling and distinct Reminder cards on the vertical timeline.

| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `task_id` | `TEXT` | `NULL REFERENCES tasks(id) ON DELETE CASCADE` |
| `occurrence_id` | `TEXT` | `NULL REFERENCES task_occurrences(id) ON DELETE CASCADE` |
| `title` | `TEXT` | `NOT NULL` |
| `remind_at_utc` | `INTEGER` | `NOT NULL` (UTC epoch ms) |
| `local_date` | `TEXT` | `NOT NULL` (`YYYY-MM-DD`) |
| `remind_time_minutes` | `INTEGER` | `NOT NULL` (`0..1439`) |
| `notification_id` | `INTEGER` | `NOT NULL UNIQUE` (stable 32-bit int for Android `AlarmManager` / notifications) |
| `status` | `TEXT` | `NOT NULL CHECK (status IN ('scheduled','triggered','dismissed','cancelled'))` |
| `created_at` | `INTEGER` | `NOT NULL` |

### 2.6 `focus_sessions`
| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `task_id` | `TEXT` | `NULL REFERENCES tasks(id) ON DELETE SET NULL` |
| `task_title_snapshot` | `TEXT` | `NULL` (preserved if task is renamed or soft-deleted) |
| `category_id_snapshot` | `TEXT` | `NULL` (preserved for focus-by-category analytics) |
| `session_mode` | `TEXT` | `NOT NULL CHECK (session_mode IN ('stopwatch','pomodoro_25_5','pomodoro_50_10','pomodoro_custom'))` |
| `phase` | `TEXT` | `NOT NULL DEFAULT 'focus' CHECK (phase IN ('focus','break'))` |
| `target_duration_seconds` | `INTEGER` | `NULL` |
| `started_at` | `INTEGER` | `NOT NULL` (UTC epoch ms) |
| `ended_at` | `INTEGER` | `NULL` (UTC epoch ms) |
| `focused_duration_seconds` | `INTEGER` | `NOT NULL DEFAULT 0 CHECK (focused_duration_seconds >= 0)` |
| `status` | `TEXT` | `NOT NULL CHECK (status IN ('running','paused','completed','discarded'))` |
| `local_date_started` | `TEXT` | `NOT NULL` (`YYYY-MM-DD`) |
| `boot_count` | `INTEGER` | `NULL` (Android boot identity for interrupted-session recovery) |
| `last_reconciled_event_id` | `TEXT` | `NULL` (idempotency marker for native widget journal replay) |
| `updated_at` | `INTEGER` | `NOT NULL` |

**Constraints & Indexes:**
- **Single Active Session Constraint:** `CREATE UNIQUE INDEX idx_single_active_focus ON focus_sessions((1)) WHERE status IN ('running', 'paused');`
- Index on `(local_date_started, status)` and `(task_id)`.

### 2.7 `focus_pauses`
| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `session_id` | `TEXT` | `NOT NULL REFERENCES focus_sessions(id) ON DELETE CASCADE` |
| `paused_at` | `INTEGER` | `NOT NULL` (UTC epoch ms) |
| `resumed_at` | `INTEGER` | `NULL` (UTC epoch ms; `NULL` while currently paused) |
| `reason` | `TEXT` | `NOT NULL DEFAULT 'user' CHECK (reason IN ('user','device_reboot'))` |

**Index:** `(session_id, paused_at)`.

### 2.8 `daily_goals`
| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `date` | `TEXT` | `NOT NULL UNIQUE` (`YYYY-MM-DD`) |
| `focus_goal_minutes` | `INTEGER` | `NOT NULL CHECK (focus_goal_minutes > 0)` |
| `task_goal_count` | `INTEGER` | `NULL CHECK (task_goal_count IS NULL OR task_goal_count > 0)` |
| `created_at` | `INTEGER` | `NOT NULL` |
| `updated_at` | `INTEGER` | `NOT NULL` |

### 2.9 `activity_records`
Independent historical log backing the Productivity Contribution Heatmap and long-term audit history.

| Column | Type | Constraints / Notes |
|---|---|---|
| `id` | `TEXT` | PK (UUID v4) |
| `activity_type` | `TEXT` | `NOT NULL CHECK (activity_type IN ('task_completed','occurrence_completed','focus_completed'))` |
| `related_record_id` | `TEXT` | `NOT NULL` (`task.id`, `occurrence.id`, or `focus_session.id`) |
| `occurred_at` | `INTEGER` | `NOT NULL` (UTC epoch ms) |
| `local_date` | `TEXT` | `NOT NULL` (`YYYY-MM-DD` in user's local timezone at `occurred_at`) |
| `utc_offset_minutes` | `INTEGER` | `NOT NULL` |
| `duration_seconds` | `INTEGER` | `NOT NULL DEFAULT 0` |
| `metadata` | `TEXT` | `NOT NULL DEFAULT '{}'` (JSON snapshot: title, category, priority, mode) |

**Constraints & Indexes:**
- **`UNIQUE(activity_type, related_record_id)`** — Ensures idempotent writes and prevents duplicate contribution counting.
- Index on `(local_date, activity_type)` and `(occurred_at)`.

### 2.10 `reconciled_widget_events` & `app_preferences`
- **`reconciled_widget_events` (`event_id` PK, `seq` INTEGER, `processed_at` INTEGER):** Guarantees idempotent replay of native Android widget/notification journal events across app restarts.
- **`app_preferences` (`key` PK, `value` TEXT, `updated_at` INTEGER):** Stores theme preference, Pomodoro defaults, week start day, notification flags, and configurable heatmap intensity thresholds so full JSON backups are completely self-contained.

---

## 3. Contribution Map & Analytics Query Integrity

- **Tasks Mode:** Counts distinct `task_completed` and `occurrence_completed` entries in `activity_records` grouped by `local_date`.
- **Focus Mode:** Sums focused minutes per `local_date` from `focus_sessions` + `focus_pauses` (intersecting non-paused intervals with local calendar-day `[00:00, 24:00)` boundaries so sessions crossing midnight attribute accurately to each day).
- **Combined Activity Mode:** Evaluates whether meaningful task completion or focus activity occurred against configurable per-mode thresholds—never combining task count and focus minutes into an arbitrary mathematical score.
- **Missed Recurring Occurrences:** Computed solely from `task_occurrences` where `scheduled_date < localToday` and `status = 'pending'` (future scheduled occurrences are never counted as missed).
