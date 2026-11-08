/// A free timer started "right now", before anyone has decided which
/// category it belongs to. It is stored on its own until it is stopped; then
/// the user picks the category and it becomes an ordinary finished block
/// (the same result a planned block gives).
class QuickSession {
  final DateTime startedAt;

  /// Seconds counted before the current running stretch (frozen on pause).
  final int accumulatedSeconds;

  /// When the current stretch began; null while paused.
  final DateTime? runningSince;

  const QuickSession({
    required this.startedAt,
    this.accumulatedSeconds = 0,
    this.runningSince,
  });

  bool get isRunning => runningSince != null;

  /// Derived from stored data, so it is right after the app was closed.
  Duration elapsedAt(DateTime now) {
    final live = runningSince == null
        ? Duration.zero
        : now.difference(runningSince!);
    return Duration(seconds: accumulatedSeconds) + (live.isNegative ? Duration.zero : live);
  }

  QuickSession paused(DateTime now) => QuickSession(
    startedAt: startedAt,
    accumulatedSeconds: elapsedAt(now).inSeconds,
  );

  QuickSession resumed(DateTime now) => QuickSession(
    startedAt: startedAt,
    accumulatedSeconds: accumulatedSeconds,
    runningSince: now,
  );

  Map<String, Object?> toMap() => {
    'id': 1,
    'startedAt': startedAt.toIso8601String(),
    'accumulatedSeconds': accumulatedSeconds,
    'runningSince': runningSince?.toIso8601String(),
  };

  factory QuickSession.fromMap(Map<String, Object?> map) => QuickSession(
    startedAt: DateTime.parse(map['startedAt'] as String),
    accumulatedSeconds: map['accumulatedSeconds'] as int? ?? 0,
    runningSince: map['runningSince'] == null
        ? null
        : DateTime.parse(map['runningSince'] as String),
  );
}
