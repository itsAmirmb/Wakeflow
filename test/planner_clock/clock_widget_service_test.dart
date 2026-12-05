import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:wakeflow/models/block.dart';
import 'package:wakeflow/models/category.dart';
import 'package:wakeflow/models/plan_slot.dart';
import 'package:wakeflow/services/clock_widget_service.dart';
import 'package:wakeflow/widgets/planner_clock/clock_geometry.dart';
import 'package:wakeflow/widgets/planner_clock/clock_model.dart';

DateTime at(int h, [int m = 0]) => DateTime(2026, 3, 10, h, m);

void main() {
  test('the widget snapshot carries window, kinds, lanes and live start', () {
    const work = Category(
      id: 'work',
      name: 'Work',
      icon: 'W',
      percentage: 1,
      minimumMinutes: 30,
      blockMinutes: 60,
    );
    final data = ClockData.build(
      window: ClockWindow.forDay(DateTime(2026, 3, 10), 240),
      blocks: [
        Block(
          id: 'b',
          categoryId: 'work',
          title: 'Deep work',
          plannedDurationMinutes: 60,
          plannedStart: at(9),
          plannedEnd: at(10),
          status: BlockStatus.active,
          runningSince: at(9, 10),
        ),
      ],
      categories: const [work],
      commitments: const [],
      planSlots: const [
        PlanSlot(
          id: 'p',
          categoryId: 'work',
          startMinutes: 540,
          endMinutes: 660,
          weekdays: {2},
        ),
      ],
      bufferMinutes: 10,
      longBreakMinutes: 30,
      now: at(9, 30),
    );
    final json = jsonDecode(ClockWidgetService.encode(data)) as Map;
    expect(json['ws'], at(4).millisecondsSinceEpoch);
    final items = json['items'] as List;
    // The suggestion comes first so the widget draws it underneath.
    expect(items.map((i) => (i as Map)['k']), ['plan', 'block']);
    final block = items[1] as Map;
    expect(block['st'], 'active');
    expect(block['lf'], at(9, 10).millisecondsSinceEpoch);
    expect(block['t'], 'Deep work');
    expect(block['n'], 1);
  });
}
