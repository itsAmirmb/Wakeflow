import 'package:flutter_test/flutter_test.dart';
import 'package:wakeflow/models/block.dart';
import 'package:wakeflow/models/category.dart';
import 'package:wakeflow/models/plan_slot.dart';
import 'package:wakeflow/widgets/planner_clock/clock_geometry.dart';
import 'package:wakeflow/widgets/planner_clock/clock_model.dart';

DateTime at(int h, [int m = 0]) => DateTime(2026, 3, 10, h, m);

const work = Category(
  id: 'work',
  name: 'Work',
  icon: 'W',
  percentage: 0.5,
  minimumMinutes: 30,
  blockMinutes: 60,
);
const study = Category(
  id: 'study',
  name: 'Study',
  icon: 'S',
  percentage: 0.5,
  minimumMinutes: 30,
  blockMinutes: 60,
);

ClockData build(List<Block> blocks, List<PlanSlot> plan) => ClockData.build(
  window: ClockWindow.forDay(DateTime(2026, 3, 10), 240),
  blocks: blocks,
  categories: const [work, study],
  commitments: const [],
  planSlots: plan,
  bufferMinutes: 10,
  longBreakMinutes: 30,
  now: at(8),
);

void main() {
  // 2026-03-10 is a Tuesday.
  const study9to11 = PlanSlot(
    id: 'p1',
    categoryId: 'study',
    startMinutes: 540,
    endMinutes: 660,
    weekdays: {2},
  );

  test('a suggestion is a faint plan item in its category colour', () {
    final data = build([], [study9to11]);
    final item = data.items.single;
    expect(item.kind, ClockItemKind.plan);
    expect(item.title, 'Study');
    expect(item.colorIndex, 1);
    expect([item.lane, item.laneCount], [0, 1]);
    expect(item.start, at(9));
    expect(item.end, at(11));
  });

  test('a suggestion never takes a lane from real work, and is drawn first', () {
    final real = Block(
      id: 'b',
      categoryId: 'work',
      title: 'b',
      plannedDurationMinutes: 60,
      plannedStart: at(9, 30),
      plannedEnd: at(10, 30),
    );
    final data = build([real], [study9to11]);
    expect(data.items.first.kind, ClockItemKind.plan);
    final block = data.itemById('block:b')!;
    expect([block.lane, block.laneCount], [0, 1]);
    expect(data.arcs.first.itemId.startsWith('plan:'), isTrue);
  });

  test('other weekdays and unknown categories are left out', () {
    const wednesday = PlanSlot(
      id: 'p2',
      categoryId: 'study',
      startMinutes: 540,
      endMinutes: 660,
      weekdays: {3},
    );
    const gone = PlanSlot(
      id: 'p3',
      categoryId: 'deleted',
      startMinutes: 540,
      endMinutes: 660,
      weekdays: {2},
    );
    expect(build([], [wednesday, gone]).items, isEmpty);
  });
}
