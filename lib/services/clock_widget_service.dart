import 'dart:convert';

import 'package:flutter/services.dart';

import '../widgets/category_timeline_bar.dart';
import '../widgets/planner_clock/clock_model.dart';

/// Sends a snapshot of the day's clock to the Android home-screen widget,
/// which draws it natively (the app is usually not running when the widget
/// refreshes). Best effort: a failure never affects the app.
class ClockWidgetService {
  ClockWidgetService._();
  static final ClockWidgetService instance = ClockWidgetService._();

  static const MethodChannel _channel = MethodChannel(
    'org.amirmb.wakeflow/widget',
  );
  static const int _neutral = 0xFF808080;
  static const int _quick = 0xFF7D5260;
  static const int _fallback = 0xFF6750A4;

  String? _last;

  /// The JSON the widget reads. Public for tests.
  static String encode(ClockData data) {
    int category(ClockItem item) => item.colorIndex >= 0
        ? categoryColor(item.colorIndex).toARGB32()
        : _fallback;

    int colorOf(ClockItem item) => switch (item.kind) {
      ClockItemKind.block => category(item),
      ClockItemKind.plan => category(item),
      ClockItemKind.commitment => _neutral,
      ClockItemKind.liveBreak => _neutral,
      ClockItemKind.quick => _quick,
    };
    return jsonEncode({
      'ws': data.window.start.millisecondsSinceEpoch,
      'items': [
        for (final item in data.items)
          {
            's': item.start.millisecondsSinceEpoch,
            'e': item.end.millisecondsSinceEpoch,
            'k': switch (item.kind) {
              ClockItemKind.plan => 'plan',
              ClockItemKind.block => 'block',
              ClockItemKind.commitment => 'commitment',
              ClockItemKind.liveBreak => 'break',
              ClockItemKind.quick => 'quick',
            },
            if (item.status != null) 'st': item.status!.name,
            'c': colorOf(item),
            'l': item.lane,
            'n': item.laneCount,
            if (item.liveFrom != null)
              'lf': item.liveFrom!.millisecondsSinceEpoch,
            't': item.title,
          },
      ],
    });
  }

  Future<void> push(ClockData data) async {
    final json = encode(data);
    if (json == _last) return;
    try {
      await _channel.invokeMethod<void>('update', {'json': json});
      _last = json;
    } on MissingPluginException {
      // Not running on Android (tests, desktop): nothing to update.
    } catch (_) {
      // The widget is optional; try again with the next change.
    }
  }
}
