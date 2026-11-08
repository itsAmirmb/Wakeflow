import '../models/block.dart';
import 'active_day.dart';
import 'database_service.dart';

/// Only one timer may count at a time: a planned block or a quick session,
/// never both. These helpers read the saved state, so they hold even if one
/// screen is stale.
class TimerGuard {
  const TimerGuard._();

  /// The routine block that is counting right now, with its day.
  static Future<({String day, Block block})?> runningBlock(
    DatabaseService db,
    DateTime now,
  ) async {
    final day = await ActiveDay.resolve(db, now);
    final blocks = await db.getBlocksForDay(day);
    for (final block in blocks) {
      if (block.status == BlockStatus.active) return (day: day, block: block);
    }
    return null;
  }

  static Future<bool> quickIsRunning(DatabaseService db) async =>
      (await db.getQuickSession())?.isRunning == true;

  /// Freezes a running block's time and marks it paused, like the Pause
  /// button on Today does.
  static Future<void> pauseBlock(
    DatabaseService db,
    String day,
    Block block,
    DateTime now,
  ) => db.updateBlock(
    day,
    block.copyWith(
      status: BlockStatus.paused,
      accumulatedSeconds: block.elapsedAt(now).inSeconds,
      runningSince: null,
    ),
  );
}
