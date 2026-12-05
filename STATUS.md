# WakeFlow — Project Status

> Current-state document. `prop.md` is the original plan and vision; **this file is the truth about what exists now.**
> Give both to any AI assistant. Where they disagree, this file wins.
> Last updated at: **v0.20.0** (branch `ling-3.0`; v0.14.12 = commit `964ad7f`).

## 1. What it is
Flutter/Dart, Android-only, local-first app (renamed from "Smart Routine"). At wake time it works out the day mode, splits the remaining usable time between categories by percentage, and generates blocks that are run with a timer. Unexpected events are handled by recalculating **only the future**; completed history is never rewritten.

Core principles (unchanged from `prop.md`): Never Zero Day · Past immutable / Current preserved / Future recalculated · Decision reduction · Simplicity first.

## 2. Tech stack
- Flutter, Dart SDK `^3.13.3`, Android only.
- Dependencies (keep it this small): `sqflite`, `path`, `flutter_local_notifications`, `timezone`. Dev: `sqflite_common_ffi`, `flutter_lints`.
- No state-management package. Screens use `setState`; `ValueNotifier` only for theme (`ThemeController`).
- Storage: SQLite via `sqflite`, **schema version 24** (`DatabaseService.schemaVersion`). `createSchema` and `upgradeSchema` must produce identical schemas.
- Native Android: `MainActivity.kt` exposes the `org.amirmb.wakeflow/alarm` method channel (alarm-stream audio). Sounds live in `res/raw`.

## 3. Implemented (vs. `prop.md` roadmap)
| Roadmap phase | State |
|---|---|
| 0–2 Environment, UI, Wake Check | Done |
| 3 Day Modes | Done; compares real wake-up with the "Wake reminder" setting (target wake time) |
| 4 Categories | Done + add/remove/reorder/enable, daily max time |
| 5 Routine Engine | Done (see §4) |
| 6–7 Timeline, Pause/Resume | Done, timer derived from stored data, survives app restart |
| 8 Checkpoints | Done, mandatory review gate + distillation |
| 9 Local storage | Done, SQLite (not SharedPreferences) |
| 10 Notifications | Done, wake reminder, block start/end, checkpoint, break-end alarm |
| 11 Statistics | Done, daily/weekly + daily history |
| 12 Polish | Partly: dark theme, empty states done; accessibility not reviewed |
| 13 Desktop | **Not started** |
| 14 Sync | **Not started** (intentionally) |

### Built beyond `prop.md`
- **Checkpoint review** lists only categories that are due (something planned by now, or time recorded); later ones are hidden.
- **Distillation** at a checkpoint: unfinished blocks above a keep-threshold become `partial`, the rest are discarded and re-planned; progress report screen.
- **Categories**: fresh installs start with a single "Daily Routine" category (existing installs keep theirs); order = `priority`, reorderable by drag in Settings and on Start Day.
- **Fixed commitments**: weekly or single-date events the planner schedules around (across every calendar day the routine spans, not only its first); weekly schedule view.
- **Breaks**: short break between blocks, long break after a category finishes.
- **Credits & rewards**: 10% of timer time becomes credit; spend on "Movie time" (`kRewards`, one entry).
- **Category notes**: checkable notes per category, tick persistence across days (configurable), user-defined order (drag handle, new notes go last), add/reorder from the in-block sheet.
- **Day timeline screen** (v0.14.12) and **category timeline bar** (percentages edited as a normalized bar).
- **Import/Export backup** (JSON).
- **Logical day**: a day resets at a configurable time (default 04:00), and an unfinished routine carries over.
- **Routine target** on the Wake screen: by target end time or by duration.
- **Finished-block editing** (Today screen): each finished block row has a visible ⋮ menu (Edit times / Delete; skipped blocks: Delete only; tapping a completed/partial row also edits) on Today and in History day detail (which also has the add button, for that past day); the app-bar button logs a finished block done without the timer (id prefix `manual-`, counts in stats/credit/checkpoint progress, never starts a break). Editing changes only what really happened, not the original plan. Credit follows corrections: shortening or deleting a block takes its credit back, so the balance can go negative (shown in red as a debt; rewards stay locked until it is earned back). Distill/new-plan still never reduce credit.
- **Theme** lives in `lib/theme/app_theme.dart` (`AppTheme.light/dark`, `Spacing`, `Radii`): one builder, 48 dp minimum touch targets, shared button/input/sheet/dialog shapes. Block-status colours are contrast-adjusted per brightness.
- **Overtime question** (`overtime.dart`): the timer keeps running past the plan without interruption; when the user taps DONE with 5+ minutes of extra time, a dialog asks to keep it all or count only the planned minutes (dismiss = keep running). The answer decides the recorded time (and so stats and credit).
- **Quick start** (Home): a second way to begin, time first and category last. Tapping it starts a free count-up timer at once (pause/resume, survives app restarts; stored in the one-row `quick_session` table, not in backups). On Stop the user taps a category and it becomes an ordinary finished block (`manual-` id, so no break is started), saved to the active day with credit. Planned blocks and quick sessions therefore end in the same thing: a `Block` row.
- **One timer at a time** (`timer_guard.dart`): a block and a quick session never count together. Starting/resuming a quick session while a block runs asks to pause the block; starting/resuming a block while a quick session runs offers to open the session. Checked against saved state.
- **Categories screen** (`categories_screen.dart`, button on Home; moved out of Settings): on/off, share, order, block size, notes, add, delete. Quick start's "What was this?" list has a Categories button too and reappears after managing them, so a category can be switched on without losing the session.
- **Circular planner clock** (v0.15.0, top of Home, `lib/widgets/planner_clock/`): a 12-hour face (1–12, 30°/hour, 0.5°/min) with two concentric rings = the 24-hour logical day (outer ring = first 12 h from the day start, inner = next 12 h; start follows `dayResetMinutes`). Blocks are coloured by category (same colour as the timeline bar) and styled by status: planned/paused = tinted + outline, running = tinted + thick outline + live fill up to the hand, completed = solid, partial = hatched, skipped = dashed, commitments = cross-hatched grey, the live break = dashed grey (planned gaps stay empty), a running quick session = a "Quick" arc. Finished blocks use their actual times, others the plan; cancelled are not drawn. Overlapping items share the ring band in lanes (max 3); blocks crossing the ring seam are split into two arcs. Tap a segment: bottom sheet (category, start/end, duration, status, elapsed/remaining); actions only navigate to Today / Quick session or open the existing block editor — the clock never starts/stops timers. Tap on empty space clears the selection. Parts: `clock_geometry.dart` (angles, rings, splitting, layout, hit testing; pure), `clock_model.dart` (`ClockData.build`, no DB), `clock_painter.dart` (static face painter + 1 s hand painter in separate `RepaintBoundary`s), `circular_planner.dart` (state, timers, selection, hub), `segment_details_sheet.dart`. Tests in `test/planner_clock/`. Limits: DST changes ignored, quick-session arc ignores pauses, parts of an item outside the logical day are clipped.
- **Clock for any day** (v0.20.0, `widgets/day_clock_card.dart`): Stats has a new "Clock" tab to browse the clock from 7 days back to 7 days ahead, including days with no activity (they still show the time plan and commitments); History → a day shows the same clock at the top. Only today has the hand and live fill; other days are static (no ring dimming, day label in the hub). Block edit/delete from the sheet works for any day; start/stop actions are not offered outside Home.
- **Week start** (v0.19.0): Settings → Day → "Week starts on" (System / Saturday / Sunday / Monday; `settings.weekStart`, schema 24, 0 = follow the phone). `WeekStart` (`services/week_start.dart`) gives the weekday order to every weekday picker (commitment editor, time plan editor and screen, commitment subtitles) and the weekly schedule's first row.
- **Time plan entries** (v0.19.0): an entry = one category + weekdays + one or more time ranges. Stored as one `plan_slots` row per range; rows with the same category and weekday set are shown and edited together (`PlanEntry.group`). Saving an entry keeps the ids of its first ranges, deletes removed ones. Ranges may not overlap each other or other slots.
- **Home-screen clock widget** (v0.19.0, Android): `ClockWidgetProvider.kt` + `ClockRenderer.kt` draw the two-ring clock natively (same geometry/styles as the Flutter painter, minus hatching) from a JSON snapshot the app pushes over channel `org.amirmb.wakeflow/widget` (`clock_widget_service.dart`, called by the Home clock whenever its data changes). The hand and running fill are drawn for the current time on each refresh: app push, a non-waking inexact alarm every 5 min, and `updatePeriodMillis` 30 min. Tap opens the app. Limits: the snapshot only changes while Home is alive (a timer started in Today shows on the widget after returning to Home); hand can lag up to ~5 min; yesterday's snapshot is not drawn after the logical day ends; no hatch patterns on partial/commitment arcs.
- **Time plan** (v0.18.1, `time_plan_screen.dart`, button on Home; table `plan_slots`, schema 23, included in backups — older backups without it restore as empty): per-weekday suggestions "from X to Y this part of the day is for category Z" (`PlanSlot`, minutes after midnight; end <= start means past midnight; overlapping slots on the same day are refused). Suggestions only: they never create blocks or touch the routine engine. On the clock they are drawn first and faintly (≈22% fill, thin outline, category colour) so real blocks (planned tint, completed solid) sit on top and never lose a lane to them; tapping one shows "Suggested" with Edit time plan. Slots are matched by the calendar weekday they start on; deleting a category deletes its slots.
- Per-event alerts (block start, block end, break end, checkpoint, commitment): on/off, default or Alarm or Silent, own tone from the phone, vibrate, repeat. In-app sounds follow the same settings. Default tones use the media route (follow headphones); Alarm style stays on the alarm stream (speaker); in-app sounds switch to media when headphones are connected.

## 4. Architecture map (`lib/`)
- `models/`: plain data + `toMap/fromMap`. `Block` (status incl. extra `partial`), `Category`, `AppSettings`, `Commitment`, `CheckpointReport`, `ProgressReport`, `Reward`, `TimelineEntry`, `DayMode`.
- `services/routine_engine.dart` (630 lines), **the core.** Pure static functions, no I/O:
  `calculateUsableMinutes`, `allocateTime` (weighted water-filling + largest-remainder rounding; min/max per category; emergency compression), `splitIntoBlocks` (balanced split: n = round(minutes / block size) blocks, time shared evenly in 5-minute steps, so sizes stay near the target and never jump with one minute), `placeOnTimeline` / `generateRoutine` (around commitments + buffers), `distill`, `recalculateFromCheckpoint`.
- `services/database_service.dart` (901 lines): all persistence, migrations, settings row.
- Pure helpers (easy to test): `day_mode_calculator`, `day_timeline`, `checkpoint_gate`, `break_state`, `credit_service`, `active_day`, `day_key`.
- `widgets/planner_clock/`: the Home clock (geometry/model are pure and unit-tested).
- `notification_service.dart`, `alarm_sound.dart`, `backup_service.dart`, `stats_service.dart`, `history_service.dart`.
- `screens/` + `widgets/`: UI. Largest: `today_screen` (1345), `settings_screen` (1069), `day_timeline_screen` (558), `home_screen` (547).

Engine input guards: public `RoutineEngine` methods throw `InvalidRoutineInput` (an `ArgumentError` with a user-safe `problem` text) for wrong input (negative minutes/gaps, empty or duplicate category ids, negative or non-finite share, block size < 1, fixed event ending before it starts, duplicate block ids). Start Day and the checkpoint preview show that message. A window with no room still returns no blocks (not an error).

Design rules already followed: state that can be derived is **derived, not stored** (break state, checkpoint due, elapsed time); engine takes inputs and returns blocks; DB is the only persistence layer.

## 5. Known issues / debt
1. **Large screens, no state layer.** `today_screen`, `settings_screen`, `database_service` are big and ~100 `setState` calls exist. Fine for now; must be split before Desktop (Phase 13). Prefer a plain `ChangeNotifier` over adding a package.
2. **Tests:** the project zip shared for review had no `test/` folder (`sqflite_common_ffi` is in dev_dependencies, the v0.5.1 commit mentions engine tests). Confirm engine tests exist and pass; the 10 test cases in `prop.md` §27 should map to real tests.
3. Android: both `SCHEDULE_EXACT_ALARM` and `USE_EXACT_ALARM` are declared. `USE_EXACT_ALARM` is restricted by Play policy; fine for personal use, review before any store release.
4. Housekeeping: `pubspec.yaml` description is still the Flutter template text; make sure `android/.gradle/` and `android/local.properties` are git-ignored.
5. Scope has grown well past the MVP in `prop.md`; each new feature adds maintenance cost.

## 6. Suggested next steps (in order)
1. Verify/restore engine tests; add cases for distill, commitments, credits.
2. Extract Today-screen logic into a small `ChangeNotifier` and shrink `today_screen`.
3. Only then: new features, then Desktop.

## 7. Working rules (for AI assistants)
- Minimal, targeted changes. No rewrites, no over-engineering, no new dependency without a stated reason.
- Explain the plan and list the files to change **before** editing; one feature at a time.
- Do not touch completed history; only recalculate the future.
- Any schema change: bump `schemaVersion`, update both `createSchema` and `upgradeSchema`, keep old installs working.
- After each change: give manual test steps, the git commit message in the `vX.Y.Z (short description)` style, and a tag when appropriate.
- Not building now: AI planner, cloud/login/sync, social features.

## 8. Git
Branches: `main`, `dev`, `storage`, `Union-Alpha` (experimental intro animation, v0.12.13-14, not merged), **`ling-3.0` = current (HEAD, v0.14.12)**.
Commit style: `vMAJOR.MINOR.PATCH (what changed)`.
