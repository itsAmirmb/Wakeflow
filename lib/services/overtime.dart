import '../models/block.dart';

/// Time a block's timer ran beyond its plan. Pure functions of saved data.
class Overtime {
  const Overtime._();

  /// Smaller overruns are not worth a question.
  static const minToAsk = Duration(minutes: 5);

  static Duration planned(Block block) =>
      Duration(minutes: block.plannedDurationMinutes);

  /// How far [elapsed] is past the plan (zero when within it).
  static Duration extra(Block block, Duration elapsed) {
    final over = elapsed - planned(block);
    return over.isNegative ? Duration.zero : over;
  }

  static bool shouldAsk(Block block, Duration elapsed) =>
      extra(block, elapsed) >= minToAsk;
}
