import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The day the week starts on, chosen in Settings. Every weekday picker and
/// the weekly schedule read their order from here so they always agree.
abstract final class WeekStart {
  /// 0 follows the phone's language; otherwise a DateTime.weekday
  /// (6 = Saturday, 7 = Sunday, 1 = Monday).
  static final ValueNotifier<int> setting = ValueNotifier(0);

  static const List<int> allowed = [0, 6, 7, 1];

  static int sanitize(Object? stored) =>
      stored is int && allowed.contains(stored) ? stored : 0;

  /// The first weekday of the week as a DateTime.weekday value.
  static int firstWeekday(BuildContext context) {
    final chosen = setting.value;
    if (chosen != 0) return chosen;
    // firstDayOfWeekIndex: 0 = Sunday ... 6 = Saturday.
    final index = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    return index == 0 ? DateTime.sunday : index;
  }

  /// DateTime.weekday values in display order, starting on [first].
  static List<int> orderFrom(int first) => [
    for (var i = 0; i < 7; i++) (first - 1 + i) % 7 + 1,
  ];

  static List<int> order(BuildContext context) =>
      orderFrom(firstWeekday(context));
}
