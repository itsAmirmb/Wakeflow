import '../models/block.dart';

/// Detects a timer that was most likely forgotten: a running block whose
/// time is far beyond its plan. Pure functions of saved data, so it works
/// after the app was closed for hours.
class StaleTimer {
  const StaleTimer._();

  /// Extra time past the plan that is still considered normal: a quarter of
  /// the block, but never less than 15 minutes.
  static Duration grace(int plannedMinutes) {
    final quarter = (plannedMinutes * 60 * 25) ~/ 100;
    return Duration(seconds: quarter < 15 * 60 ? 15 * 60 : quarter);
  }

  static bool isStale(Block block, DateTime now) =>
      block.status == BlockStatus.active &&
      block.runningSince != null &&
      block.elapsedAt(now) >
          Duration(minutes: block.plannedDurationMinutes) +
              grace(block.plannedDurationMinutes);

  /// The moment the running timer reached the planned length, i.e. the
  /// natural "I probably stopped here" point. Null when not running.
  static DateTime? plannedEndAt(Block block) {
    final since = block.runningSince;
    if (since == null) return null;
    final remaining =
        Duration(minutes: block.plannedDurationMinutes) -
        Duration(seconds: block.accumulatedSeconds);
    return since.add(remaining);
  }
}
