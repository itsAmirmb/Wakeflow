import 'dart:convert';

import '../models/checkpoint_report.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import '../models/block.dart';
import '../models/quick_session.dart';
import '../models/category.dart';
import '../models/commitment.dart';
import '../models/plan_slot.dart';
import '../models/day_mode.dart';
import '../models/app_settings.dart';
import '../models/category_note.dart';
import '../models/reward.dart';
import 'credit_service.dart';
import '../data/default_categories.dart';

/// Thin wrapper around a single sqflite database.
///
/// Two tables:
/// - `categories`: the user's category config (seeded from
///   [defaultCategories] the first time the app runs).
/// - `blocks`: every block ever generated, tagged with the `day`
///   (yyyy-MM-dd) it belongs to. "Today" = blocks where day == today.
///   "History" = every other day's blocks, grouped by day.
class DatabaseService {
  DatabaseService._internal();

  @visibleForTesting
  DatabaseService.forTesting(Database database) : _db = database;
  static final DatabaseService instance = DatabaseService._internal();

  Database? _db;

  Future<Database> get database async {
    _db ??= await _open();
    return _db!;
  }

  /// Bump with every schema change (also written into backups).
  static const int schemaVersion = 24;

  /// Every table that holds user data, in a safe restore order.
  static const List<String> backupTables = [
    'settings',
    'categories',
    'category_notes',
    'commitments',
    'plan_slots',
    'day_meta',
    'blocks',
    'checkpoints',
    'credit_ledger',
  ];

  Future<Database> _open() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'wakeflow.db');

    return openDatabase(
      path,
      version: schemaVersion,
      onCreate: createSchema,
      onUpgrade: upgradeSchema,
    );
  }

  /// Adds [column] to [table] only when the table exists and lacks it.
  ///
  /// Schema changes used to live only in `onUpgrade`, so an install that
  /// already reached the newest version number without the column (the
  /// v5 release bug: fresh installs created `day_meta` without `dayEnd`)
  /// never converged. Checking `PRAGMA table_info` makes every path —
  /// fresh create, any historical upgrade path, or a DB stamped with a
  /// newer version than its columns — end up with the same schema.
  /// A missing table is skipped: CREATE TABLE hooks own whole tables.
  @visibleForTesting
  static Future<void> ensureColumn(
    DatabaseExecutor db,
    String table,
    String column,
    String definition,
  ) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    if (info.isEmpty || info.any((row) => row['name'] == column)) {
      return;
    }
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
  }

  /// Full schema for a fresh install. Also reused by [upgradeSchema] when
  /// an old install is missing whole tables.
  @visibleForTesting
  static Future<void> createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        icon TEXT NOT NULL,
        percentage REAL NOT NULL,
        minimumMinutes INTEGER NOT NULL,
        preferredBlockMinMinutes INTEGER NOT NULL,
        preferredBlockMaxMinutes INTEGER NOT NULL,
        priority INTEGER NOT NULL,
        enabled INTEGER NOT NULL,
        maximumMinutes INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE blocks (
        id TEXT PRIMARY KEY,
        day TEXT NOT NULL,
        categoryId TEXT NOT NULL,
        title TEXT NOT NULL,
        plannedDurationMinutes INTEGER NOT NULL,
        plannedStart TEXT,
        plannedEnd TEXT,
        actualStart TEXT,
        actualEnd TEXT,
        status TEXT NOT NULL,
        accumulatedSeconds INTEGER NOT NULL DEFAULT 0,
        runningSince TEXT
      )
    ''');
    await db.execute('CREATE INDEX idx_blocks_day ON blocks(day)');

    await _createDayMetaTable(db);
    await _createSettingsTable(db);
    await _createCheckpointsTable(db);
    await _createCommitmentsTable(db);
    await _createCreditLedgerTable(db);
    await _createCategoryNotesTable(db);
    await _createQuickSessionTable(db);
    await _createPlanSlotsTable(db);

    // Seed categories on first run so the app always has something
    // to allocate time against.
    final batch = db.batch();
    for (final category in defaultCategories) {
      batch.insert('categories', category.toMap());
    }
    await batch.commit(noResult: true);
  }

  @visibleForTesting
  static Future<void> upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    // v1 -> v2: added day_meta (needed to resume today's routine
    // after the app is killed). Older installs already have
    // categories/blocks from v1, so only add what's missing.
    if (oldVersion < 2) {
      await _createDayMetaTable(db);
    }
    // v2 -> v3: added settings (buffer minutes, wake reminder time).
    if (oldVersion < 3) {
      await _createSettingsTable(db);
    }
    // v3 -> v4: added themeMode to settings (light/dark/system).
    if (oldVersion < 4) {
      // settings table won't exist yet if upgrading straight from
      // v1/v2 in the same run — _createSettingsTable already
      // includes themeMode for that case, so only ALTER when the
      // table was already there.
      if (oldVersion >= 3) {
        await db.execute(
          "ALTER TABLE settings ADD COLUMN themeMode TEXT NOT NULL DEFAULT 'system'",
        );
      }
    }
    // v4 -> v5: routines now store their chosen deadline. NULL is
    // intentional for rows written before this existed: callers use
    // the last persisted planned end as fallback.
    //
    // v5 -> v6: the v5 release created day_meta WITHOUT dayEnd on fresh
    // installs (onCreate never ran the ALTER), crashing Generate with
    // "no column named dayEnd". Version 6 re-runs the migration on those
    // devices. ensureColumn also reconciles columns a pre-0.9.1 v1
    // install never received (timer columns on blocks). The guards are
    // unconditional: every ensureColumn call is a no-op when its table
    // or column is already correct, and _createDayMetaTable uses
    // IF NOT EXISTS.
    if (oldVersion < 6) {
      await ensureColumn(db, 'day_meta', 'dayEnd', 'TEXT');
      await ensureColumn(
        db,
        'blocks',
        'accumulatedSeconds',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await ensureColumn(db, 'blocks', 'runningSince', 'TEXT');
    }
    if (oldVersion < 7) {
      await ensureColumn(db, 'settings', 'checkpointTimes', "TEXT NOT NULL DEFAULT '[]'");
      await _createCheckpointsTable(db);
    }
    // v8 -> v9: distillation keep-threshold (columns are idempotent, so any
    // earlier path converges on the same schema).
    if (oldVersion < 9) {
      await ensureColumn(
        db,
        'settings',
        'distillKeepMode',
        "TEXT NOT NULL DEFAULT 'minutes'",
      );
      await ensureColumn(
        db,
        'settings',
        'distillKeepValue',
        'INTEGER NOT NULL DEFAULT 5',
      );
    }
    // v19 -> v20: ticks remember their day; optional reset on a new day.
    if (oldVersion < 20) {
      await ensureColumn(db, 'category_notes', 'doneDay', 'TEXT');
      await ensureColumn(
        db,
        'settings',
        'keepNoteTicks',
        'INTEGER NOT NULL DEFAULT 1',
      );
    }
    // v18 -> v19: notes can be ticked off.
    if (oldVersion < 19) {
      await ensureColumn(db, 'category_notes', 'doneAt', 'TEXT');
    }
    // v17 -> v18: notes attached to categories.
    if (oldVersion < 18) {
      await _createCategoryNotesTable(db);
    }
    // v16 -> v17: remember the last routine target.
    if (oldVersion < 17) {
      await ensureColumn(
        db,
        'settings',
        'targetMode',
        "TEXT NOT NULL DEFAULT 'targetTime'",
      );
      await ensureColumn(
        db,
        'settings',
        'targetTimeMinutes',
        'INTEGER NOT NULL DEFAULT 1110',
      );
      await ensureColumn(
        db,
        'settings',
        'targetDurationMinutes',
        'INTEGER NOT NULL DEFAULT 480',
      );
    }
    // v15 -> v16: user-chosen break-end alarm.
    if (oldVersion < 16) {
      await ensureColumn(db, 'settings', 'breakAlarmUri', 'TEXT');
      await ensureColumn(db, 'settings', 'breakAlarmTitle', 'TEXT');
    }
    // v14 -> v15: credit ledger (earned from timer time, spent on rewards).
    if (oldVersion < 15) {
      await _createCreditLedgerTable(db);
    }
    // v13 -> v14: long break after a finished category.
    if (oldVersion < 14) {
      await ensureColumn(
        db,
        'settings',
        'longBreakMinutes',
        'INTEGER NOT NULL DEFAULT 30',
      );
    }
    // v12 -> v13: fixed commitments (classes, work shifts).
    if (oldVersion < 13) {
      await _createCommitmentsTable(db);
    }
    // v11 -> v12: per-event alert styles (JSON).
    if (oldVersion < 12) {
      await ensureColumn(db, 'settings', 'alerts', "TEXT NOT NULL DEFAULT '{}'");
    }
    // v10 -> v11: optional per-category daily maximum (NULL = no limit).
    if (oldVersion < 11) {
      await ensureColumn(db, 'categories', 'maximumMinutes', 'INTEGER');
    }
    // v9 -> v10: configurable day-reset time (default 04:00).
    if (oldVersion < 10) {
      await ensureColumn(
        db,
        'settings',
        'dayResetMinutes',
        'INTEGER NOT NULL DEFAULT 240',
      );
    }
    // v20 -> v21: notes have a user-defined order. Existing notes keep the
    // order they were created in (oldest first, new notes go to the end).
    // Kept last so the notes table is guaranteed to exist by now.
    if (oldVersion < 21) {
      await ensureColumn(
        db,
        'category_notes',
        'position',
        'INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute('''UPDATE category_notes SET position = (
        SELECT COUNT(*) FROM category_notes n2
        WHERE n2.categoryId = category_notes.categoryId
          AND (n2.createdAt < category_notes.createdAt
            OR (n2.createdAt = category_notes.createdAt
              AND n2.id < category_notes.id)))''');
    }
    // v21 -> v22: the free timer of Quick start.
    if (oldVersion < 22) {
      await _createQuickSessionTable(db);
    }
    // v22 -> v23: suggested time plan (category by weekday and time).
    if (oldVersion < 23) {
      await _createPlanSlotsTable(db);
    }
    // v23 -> v24: the first day of the week (0 = follow the phone).
    if (oldVersion < 24) {
      await ensureColumn(
        db,
        'settings',
        'weekStart',
        'INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  /// Suggested time slots per category and weekday (shown on the clock only).
  static Future<void> _createPlanSlotsTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS plan_slots (
      id TEXT PRIMARY KEY, categoryId TEXT NOT NULL,
      startMinutes INTEGER NOT NULL, endMinutes INTEGER NOT NULL,
      weekdays TEXT NOT NULL DEFAULT ''
    )''');
  }

  /// At most one running free timer (id is always 1). Transient, so it is not
  /// part of backups.
  static Future<void> _createQuickSessionTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS quick_session (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      startedAt TEXT NOT NULL,
      accumulatedSeconds INTEGER NOT NULL DEFAULT 0,
      runningSince TEXT
    )''');
  }

  /// Append-only ledger. Earn rows are one per block (unique blockId) and only
  /// ever grow, so re-saving a block can never double-count; spend rows are
  /// negative. Kept apart from `blocks` so credits survive distilling.
  static Future<void> _createCreditLedgerTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS credit_ledger (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      kind TEXT NOT NULL,
      blockId TEXT,
      creditSeconds INTEGER NOT NULL,
      rewardId TEXT,
      rewardTitle TEXT,
      createdAt TEXT NOT NULL
    )''');
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_credit_block '
      'ON credit_ledger(blockId) WHERE blockId IS NOT NULL',
    );
  }

  static Future<void> _createCategoryNotesTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS category_notes (
      id TEXT PRIMARY KEY,
      categoryId TEXT NOT NULL,
      text TEXT NOT NULL,
      createdAt TEXT NOT NULL,
      updatedAt TEXT NOT NULL,
      doneAt TEXT,
      doneDay TEXT,
      position INTEGER NOT NULL DEFAULT 0
    )''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_notes_category '
      'ON category_notes(categoryId)',
    );
  }

  static Future<void> _createCommitmentsTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS commitments (
      id TEXT PRIMARY KEY, title TEXT NOT NULL,
      startMinutes INTEGER NOT NULL, endMinutes INTEGER NOT NULL,
      weekdays TEXT NOT NULL DEFAULT '', onDate TEXT,
      enabled INTEGER NOT NULL DEFAULT 1
    )''');
  }

  static Future<void> _createCheckpointsTable(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS checkpoints (
      id TEXT PRIMARY KEY, day TEXT NOT NULL, reviewedAt TEXT NOT NULL,
      report TEXT NOT NULL, assessments TEXT NOT NULL, note TEXT NOT NULL,
      recalculated INTEGER NOT NULL
    )''');
  }

  /// Reflection and optional future replacement commit together.
  Future<void> saveCheckpoint({
    required String id, required String day, required CheckpointReport report,
    required Map<String, CheckpointAssessment> assessments,
    required String note, List<Block>? proposed,
    // Progress summary of a checkpoint distillation, stored in the report.
    Map<String, Object?>? distill,
    // Pins the deadline when blocks are replaced, so it can't shift with them.
    DateTime? persistDayEnd,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('checkpoints', {
        'id': id, 'day': day, 'reviewedAt': report.now.toIso8601String(),
        'report': jsonEncode({
          ...report.toJson(),
          if (distill != null) 'distill': distill,
        }),
        'assessments': jsonEncode(assessments.map((k, v) => MapEntry(k, v.name))),
        'note': note, 'recalculated': proposed == null ? 0 : 1,
      });
      if (proposed != null) {
        await _accrueDay(txn, day);
        await txn.delete('blocks', where: 'day = ?', whereArgs: [day]);
        for (final block in proposed) {
          await txn.insert('blocks', block.toMap(day: day));
        }
        if (persistDayEnd != null) {
          await txn.update(
            'day_meta',
            {'dayEnd': persistDayEnd.toIso8601String()},
            where: 'day = ? AND dayEnd IS NULL',
            whereArgs: [day],
          );
        }
      }
    });
  }

  Future<List<Map<String, Object?>>> getCheckpoints(String day) async {
    final db = await database;
    return db.query('checkpoints', where: 'day = ?', whereArgs: [day], orderBy: 'reviewedAt DESC');
  }

  static Future<void> _createDayMetaTable(Database db) async {
    // One row per day: the day-mode and wake time a routine was
    // generated with. Needed to resume "today" on app restart
    // without re-asking the user to wake up. dayEnd is part of the
    // CREATE now — a fresh v6 install must not depend on onUpgrade
    // to add it (that was the v5 release bug).
    await db.execute('''
      CREATE TABLE IF NOT EXISTS day_meta (
        day TEXT PRIMARY KEY,
        dayMode TEXT NOT NULL,
        wakeTime TEXT NOT NULL,
        dayEnd TEXT
      )
    ''');
  }

  static Future<void> _createSettingsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        id INTEGER PRIMARY KEY,
        bufferMinutes INTEGER NOT NULL,
        longBreakMinutes INTEGER NOT NULL DEFAULT 30,
        breakAlarmUri TEXT,
        breakAlarmTitle TEXT,
        targetMode TEXT NOT NULL DEFAULT 'targetTime',
        targetTimeMinutes INTEGER NOT NULL DEFAULT 1110,
        targetDurationMinutes INTEGER NOT NULL DEFAULT 480,
        keepNoteTicks INTEGER NOT NULL DEFAULT 1,
        wakeReminderHour INTEGER NOT NULL,
        wakeReminderMinute INTEGER NOT NULL,
        themeMode TEXT NOT NULL DEFAULT 'system',
        checkpointTimes TEXT NOT NULL DEFAULT '[]',
        distillKeepMode TEXT NOT NULL DEFAULT 'minutes',
        distillKeepValue INTEGER NOT NULL DEFAULT 5,
        dayResetMinutes INTEGER NOT NULL DEFAULT 240,
        weekStart INTEGER NOT NULL DEFAULT 0,
        alerts TEXT NOT NULL DEFAULT '{}'
      )
    ''');
  }

  // ---------- Categories ----------

  Future<List<Category>> getCategories() async {
    final db = await database;
    final rows = await db.query('categories', orderBy: 'priority ASC');
    return rows.map(Category.fromMap).toList();
  }

  Future<void> saveCategory(Category category) async {
    final db = await database;
    await db.insert(
      'categories',
      category.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Saves several categories atomically (used when Start Day persists the
  /// edited order, enabled flags and sliders in one go).
  Future<void> saveCategories(List<Category> categories) async {
    final db = await database;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final category in categories) {
        batch.insert(
          'categories',
          category.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Alias kept explicit for Settings-screen call sites — same
  /// insert-or-replace as saveCategory, used when editing an existing
  /// category rather than seeding a new one.
  Future<void> updateCategory(Category category) => saveCategory(category);

  // ---------- Commitments ----------

  Future<List<Commitment>> getCommitments() async {
    final db = await database;
    final rows = await db.query('commitments', orderBy: 'startMinutes ASC');
    return rows.map(Commitment.fromMap).toList();
  }

  Future<void> saveCommitment(Commitment commitment) async {
    final db = await database;
    await db.insert(
      'commitments',
      commitment.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCommitment(String id) async {
    final db = await database;
    await db.delete('commitments', where: 'id = ?', whereArgs: [id]);
  }

  // ---------- Time plan ----------

  Future<List<PlanSlot>> getPlanSlots() async {
    final db = await database;
    final rows = await db.query('plan_slots', orderBy: 'startMinutes ASC');
    return rows.map(PlanSlot.fromMap).toList();
  }

  Future<void> savePlanSlot(PlanSlot slot) async {
    final db = await database;
    await db.insert(
      'plan_slots',
      slot.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deletePlanSlot(String id) async {
    final db = await database;
    await db.delete('plan_slots', where: 'id = ?', whereArgs: [id]);
  }

  /// Enabled commitments that happen on the given routine day (yyyy-MM-dd).
  Future<List<Commitment>> getCommitmentsForDay(String day) async {
    final date = DateTime.parse(day);
    return (await getCommitments()).where((c) => c.occursOn(date)).toList();
  }

  /// Removes a category. Its past blocks are kept: Stats and reports rebuild
  /// the category from the blocks' own category id and title.
  Future<void> deleteCategory(String id) async {
    final db = await database;
    // Notes belong to their category; removing it must not leave them behind.
    await db.transaction((txn) async {
      await txn.delete('category_notes', where: 'categoryId = ?', whereArgs: [id]);
      await txn.delete('plan_slots', where: 'categoryId = ?', whereArgs: [id]);
      await txn.delete('categories', where: 'id = ?', whereArgs: [id]);
    });
  }

  // ---------- Backup / restore ----------

  Future<Map<String, List<Map<String, Object?>>>> exportAllTables() async {
    final db = await database;
    final tables = <String, List<Map<String, Object?>>>{};
    for (final table in backupTables) {
      tables[table] = await db.query(table);
    }
    return tables;
  }

  /// Replaces the content of every backup table, atomically: if anything
  /// fails the transaction rolls back and the current data is untouched.
  /// Columns the current schema does not have are ignored, columns the
  /// backup lacks fall back to their defaults (older backups).
  Future<void> replaceAllTables(
    Map<String, List<Map<String, Object?>>> tables,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final table in backupTables.reversed) {
        await txn.delete(table);
      }
      for (final table in backupTables) {
        final rows = tables[table] ?? const <Map<String, Object?>>[];
        if (rows.isEmpty) continue;
        final info = await txn.rawQuery('PRAGMA table_info($table)');
        final columns = {for (final c in info) c['name'] as String};
        final batch = txn.batch();
        for (final row in rows) {
          batch.insert(table, {
            for (final entry in row.entries)
              if (columns.contains(entry.key)) entry.key: entry.value,
          });
        }
        await batch.commit(noResult: true);
      }
    });
  }

  // ---------- Category notes ----------

  /// In the user's order (new notes last), with ticks that no longer count
  /// today shown as open.
  Future<List<CategoryNote>> getNotes(
    String categoryId, {
    required String today,
    required bool keepAcrossDays,
  }) async {
    final db = await database;
    final rows = await db.query(
      'category_notes',
      where: 'categoryId = ?',
      whereArgs: [categoryId],
      orderBy: 'position ASC, createdAt ASC, id ASC',
    );
    return [
      for (final row in rows)
        CategoryNote.fromMap(row).effective(today, keepAcrossDays: keepAcrossDays),
    ];
  }

  /// Notes and ticked-off notes per category id (categories without notes
  /// are absent). Uses the same expiry rule as [getNotes].
  Future<Map<String, NoteStats>> getNoteStats({
    required String today,
    required bool keepAcrossDays,
  }) async {
    final db = await database;
    final rows = await db.query('category_notes');
    final totals = <String, int>{};
    final done = <String, int>{};
    for (final row in rows) {
      final note = CategoryNote.fromMap(row);
      totals[note.categoryId] = (totals[note.categoryId] ?? 0) + 1;
      if (note.isDoneOn(today, keepAcrossDays: keepAcrossDays)) {
        done[note.categoryId] = (done[note.categoryId] ?? 0) + 1;
      }
    }
    return {
      for (final entry in totals.entries)
        entry.key: NoteStats(entry.value, done[entry.key] ?? 0),
    };
  }

  /// Ticks a note off ([doneAt] and its [doneDay] set) or re-opens it (null).
  Future<void> setNoteDone(
    String id,
    DateTime? doneAt,
    String? doneDay,
  ) async {
    final db = await database;
    await db.update(
      'category_notes',
      {'doneAt': doneAt?.toIso8601String(), 'doneDay': doneDay},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> uncheckAllNotes(String categoryId) async {
    final db = await database;
    await db.update(
      'category_notes',
      {'doneAt': null, 'doneDay': null},
      where: 'categoryId = ?',
      whereArgs: [categoryId],
    );
  }

  /// Adds a new note at the end of its category's list.
  Future<void> addNote(CategoryNote note) async {
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT MAX(position) AS last FROM category_notes WHERE categoryId = ?',
        [note.categoryId],
      );
      final last = rows.first['last'] as int?;
      await txn.insert(
        'category_notes',
        CategoryNote(
          id: note.id,
          categoryId: note.categoryId,
          text: note.text,
          createdAt: note.createdAt,
          updatedAt: note.updatedAt,
          position: last == null ? 0 : last + 1,
        ).toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// Saves the new order: [orderedIds] is the whole list of the category's
  /// note ids, first to last.
  Future<void> reorderNotes(List<String> orderedIds) async {
    final db = await database;
    await db.transaction((txn) async {
      for (var i = 0; i < orderedIds.length; i++) {
        await txn.update(
          'category_notes',
          {'position': i},
          where: 'id = ?',
          whereArgs: [orderedIds[i]],
        );
      }
    });
  }

  /// Insert-or-replace of an existing note (edit, or undo of a delete, which
  /// puts it back at its old position).
  Future<void> saveNote(CategoryNote note) async {
    final db = await database;
    await db.insert(
      'category_notes',
      note.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteNote(String id) async {
    final db = await database;
    await db.delete('category_notes', where: 'id = ?', whereArgs: [id]);
  }

  // ---------- Blocks ----------

  /// Replaces all blocks for [day] with [blocks]. Used when a fresh
  /// routine is generated (day-mode screen) or when a checkpoint
  /// recalculates the remaining day.
  Future<void> saveBlocksForDay(String day, List<Block> blocks) async {
    final db = await database;
    await db.transaction((txn) async {
      await _accrueDay(txn, day);
      await txn.delete('blocks', where: 'day = ?', whereArgs: [day]);
      final batch = txn.batch();
      for (final block in blocks) {
        batch.insert('blocks', block.toMap(day: day));
      }
      await batch.commit(noResult: true);
    });
  }

  /// Updates a single block's row in place (used for START/PAUSE/
  /// COMPLETE/SKIP, so we don't touch the other blocks in the day).
  Future<void> updateBlock(String day, Block block) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'blocks',
        block.toMap(day: day),
        where: 'id = ?',
        whereArgs: [block.id],
      );
      // A running timer is credited when it stops (pause/complete/skip).
      if (block.status != BlockStatus.active) {
        await _accrueCredit(txn, [block], DateTime.now(), exact: true);
      }
    });
  }

  Future<QuickSession?> getQuickSession() async {
    final db = await database;
    final rows = await db.query('quick_session', limit: 1);
    return rows.isEmpty ? null : QuickSession.fromMap(rows.first);
  }

  Future<void> saveQuickSession(QuickSession session) async {
    final db = await database;
    await db.insert(
      'quick_session',
      session.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> discardQuickSession() async {
    final db = await database;
    await db.delete('quick_session');
  }

  /// Stores the finished [block] on [day] and clears the free timer in one
  /// transaction, so the time is never saved twice or lost.
  Future<void> finishQuickSession(String day, Block block) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('blocks', block.toMap(day: day));
      await _accrueCredit(txn, [block], DateTime.now());
      await txn.delete('quick_session');
    });
  }

  /// Adds one finished block to [day] (a block logged by hand) and credits its
  /// recorded time like any other finished block.
  Future<void> addBlock(String day, Block block) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('blocks', block.toMap(day: day));
      await _accrueCredit(txn, [block], DateTime.now());
    });
  }

  /// Removes one block and the credit it earned. If that credit was already
  /// spent, the balance goes negative: a debt paid off by later work.
  Future<void> deleteBlock(String id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('blocks', where: 'id = ?', whereArgs: [id]);
      await txn.delete(
        'credit_ledger',
        where: "kind = 'earn' AND blockId = ?",
        whereArgs: [id],
      );
    });
  }

  Future<List<Block>> getBlocksForDay(String day) async {
    final db = await database;
    final rows = await db.query(
      'blocks',
      where: 'day = ?',
      whereArgs: [day],
      orderBy: 'plannedStart ASC',
    );
    return rows.map(Block.fromMap).toList();
  }

  /// Days that have a routine, newest first, one page at a time.
  Future<List<String>> getBlockDaysPage({int limit = 30, int offset = 0}) async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT day FROM blocks ORDER BY day DESC LIMIT ? OFFSET ?',
      [limit, offset],
    );
    return [for (final row in rows) row['day'] as String];
  }

  /// Blocks of several days in one query, grouped by day.
  Future<Map<String, List<Block>>> getBlocksForDays(List<String> days) async {
    if (days.isEmpty) return {};
    final db = await database;
    final rows = await db.query(
      'blocks',
      where: 'day IN (${List.filled(days.length, '?').join(',')})',
      whereArgs: days,
      orderBy: 'plannedStart ASC',
    );
    final byDay = <String, List<Block>>{};
    for (final row in rows) {
      byDay.putIfAbsent(row['day'] as String, () => []).add(Block.fromMap(row));
    }
    return byDay;
  }

  // ---------- Credits ----------

  /// Credits the real timer time of [blocks] (idempotent). By default a
  /// block's earn row only ever grows to the largest value seen, so progress
  /// discarded by a distill or a new plan still counts. With [exact] the row
  /// follows the block's current time instead: used when the user corrects a
  /// block's times, so shortening it takes credit back (the balance may go
  /// negative: a debt).
  static Future<void> _accrueCredit(
    DatabaseExecutor txn,
    Iterable<Block> blocks,
    DateTime now, {
    bool exact = false,
  }) async {
    for (final block in blocks) {
      final timerSeconds = block.recordedSeconds > block.elapsedAt(now).inSeconds
          ? block.recordedSeconds
          : block.elapsedAt(now).inSeconds;
      final earned = Credits.earnedSeconds(timerSeconds);
      if (earned <= 0 && !exact) continue;
      final rows = await txn.query(
        'credit_ledger',
        columns: ['id', 'creditSeconds'],
        where: 'blockId = ?',
        whereArgs: [block.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        if (earned <= 0) continue;
        await txn.insert('credit_ledger', {
          'kind': 'earn',
          'blockId': block.id,
          'creditSeconds': earned,
          'createdAt': now.toIso8601String(),
        });
      } else if (exact
          ? earned != (rows.first['creditSeconds'] as int)
          : earned > (rows.first['creditSeconds'] as int)) {
        await txn.update(
          'credit_ledger',
          {'creditSeconds': earned},
          where: 'id = ?',
          whereArgs: [rows.first['id']],
        );
      }
    }
  }

  /// Rows of a day are about to be replaced or dropped (distill, new plan):
  /// bank their timer time first so discarded progress still earns credit.
  static Future<void> _accrueDay(DatabaseExecutor txn, String day) async {
    final rows = await txn.query('blocks', where: 'day = ?', whereArgs: [day]);
    await _accrueCredit(txn, rows.map(Block.fromMap), DateTime.now());
  }

  static Future<int> _balance(DatabaseExecutor db) async {
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(creditSeconds), 0) AS total FROM credit_ledger',
    );
    return (rows.first['total'] as int?) ?? 0;
  }

  /// Current balance in credit seconds (see [Credits]).
  Future<int> getCreditBalance() async => _balance(await database);

  /// Spends [reward]'s cost. The balance check and the spend row share one
  /// transaction, so a double tap can never overspend.
  Future<void> redeemReward(Reward reward) async {
    final db = await database;
    await db.transaction((txn) async {
      final cost = Credits.costSeconds(reward.costCredits);
      final balance = await _balance(txn);
      if (balance < cost) throw InsufficientCreditsException(balance, cost);
      await txn.insert('credit_ledger', {
        'kind': 'spend',
        'creditSeconds': -cost,
        'rewardId': reward.id,
        'rewardTitle': reward.title,
        'createdAt': DateTime.now().toIso8601String(),
      });
    });
  }

  Future<List<Map<String, Object?>>> getRedemptions({int limit = 50}) async {
    final db = await database;
    return db.query(
      'credit_ledger',
      where: "kind = 'spend'",
      orderBy: 'createdAt DESC',
      limit: limit,
    );
  }

  // ---------- Day meta (dayMode + wakeTime per day) ----------

  Future<void> saveDayMeta({
    required String day,
    required DayMode dayMode,
    required DateTime wakeTime,
    DateTime? dayEnd,
  }) async {
    final db = await database;
    await db.insert('day_meta', {
      'day': day,
      'dayMode': dayMode.name,
      'wakeTime': wakeTime.toIso8601String(),
      'dayEnd': dayEnd?.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Returns (dayMode, wakeTime, dayEnd) for [day], or null if no routine
  /// has been generated for that day yet. [dayEnd] is null for routines
  /// created before the deadline was persisted (schema v5).
  Future<(DayMode, DateTime, DateTime?)?> getDayMeta(String day) async {
    final db = await database;
    final rows = await db.query('day_meta', where: 'day = ?', whereArgs: [day]);
    if (rows.isEmpty) return null;
    final row = rows.first;
    return (
      DayMode.values.byName(row['dayMode'] as String),
      DateTime.parse(row['wakeTime'] as String),
      row['dayEnd'] == null ? null : DateTime.parse(row['dayEnd'] as String),
    );
  }

  /// Writes a day's metadata and its blocks atomically. Either both land
  /// or neither does, so a crash mid-generation can never leave a day
  /// resumable with no blocks (or blocks with no meta).
  Future<void> saveDayRoutine({
    required String day,
    required DayMode dayMode,
    required DateTime wakeTime,
    DateTime? dayEnd,
    required List<Block> blocks,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('day_meta', {
        'day': day,
        'dayMode': dayMode.name,
        'wakeTime': wakeTime.toIso8601String(),
        'dayEnd': dayEnd?.toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _accrueDay(txn, day);
      await txn.delete('blocks', where: 'day = ?', whereArgs: [day]);
      final batch = txn.batch();
      for (final block in blocks) {
        batch.insert('blocks', block.toMap(day: day));
      }
      await batch.commit(noResult: true);
    });
  }

  /// Most recent day before [beforeDay] that still has blocks waiting to run
  /// (pending, active or paused). Such a routine carries over past the day
  /// reset time until it is finished or distilled.
  Future<String?> latestUnfinishedDayBefore(String beforeDay) async {
    final db = await database;
    final rows = await db.query(
      'blocks',
      columns: ['DISTINCT day'],
      where: "day < ? AND status IN ('pending', 'active', 'paused')",
      whereArgs: [beforeDay],
      orderBy: 'day DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['day'] as String;
  }

  /// All distinct days that have blocks, excluding [today] — this is
  /// the simple "history" list (no separate history table needed).
  Future<List<String>> getHistoryDays(String today) async {
    final db = await database;
    final rows = await db.query(
      'blocks',
      columns: ['DISTINCT day'],
      where: 'day != ?',
      whereArgs: [today],
      orderBy: 'day DESC',
    );
    return rows.map((r) => r['day'] as String).toList();
  }

  // ---------- Settings ----------

  Future<AppSettings> getSettings() async {
    final db = await database;
    final rows = await db.query('settings', where: 'id = 0');
    if (rows.isEmpty) {
      // No row yet (first run) — return defaults without writing,
      // saveSettings() will create the row the first time the user
      // actually changes something.
      return const AppSettings();
    }
    return AppSettings.fromMap(rows.first);
  }

  Future<void> saveSettings(AppSettings settings) async {
    final db = await database;
    await db.insert(
      'settings',
      settings.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
