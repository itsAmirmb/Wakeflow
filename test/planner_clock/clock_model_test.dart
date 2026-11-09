import 'package:flutter_test/flutter_test.dart';
import 'package:wakeflow/models/block.dart';
import 'package:wakeflow/models/category.dart';
import 'package:wakeflow/models/commitment.dart';
import 'package:wakeflow/models/quick_session.dart';
import 'package:wakeflow/widgets/planner_clock/clock_geometry.dart';
import 'package:wakeflow/widgets/planner_clock/clock_model.dart';

DateTime at(int h, [int m = 0, int s = 0]) => DateTime(2026, 3, 10, h, m, s);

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

Block block(
  String id,
  String category,
  DateTime start,
  DateTime end, {
  BlockStatus status = BlockStatus.pending,
  DateTime? actualStart,
  DateTime? actualEnd,
  DateTime? runningSince,
}) => Block(
  id: id,
  categoryId: category,
  title: id,
  plannedDurationMinutes: end.difference(start).inMinutes,
  plannedStart: start,
  plannedEnd: end,
  actualStart: actualStart,
  actualEnd: actualEnd,
  status: status,
  runningSince: runningSince,
);

ClockData build(
  List<Block> blocks, {
  DateTime? now,
  QuickSession? quick,
  List<Commitment> commitments = const [],
}) => ClockData.build(
  window: ClockWindow.forDay(DateTime(2026, 3, 10), 240),
  blocks: blocks,
  categories: const [work, study],
  commitments: commitments,
  quick: quick,
  bufferMinutes: 10,
  longBreakMinutes: 30,
  now: now ?? at(8),
);

void main() {
  test('planned blocks use the plan, finished blocks what happened', () {
    final data = build([
      block('done', 'work', at(9), at(10),
          status: BlockStatus.completed,
          actualStart: at(9, 5),
          actualEnd: at(10, 20)),
      block('next', 'study', at(11), at(12)),
    ]);
    final done = data.itemById('block:done')!;
    expect(done.start, at(9, 5));
    expect(done.end, at(10, 20));
    final next = data.itemById('block:next')!;
    expect(next.start, at(11));
    expect(next.colorIndex, 1);
  });

  test('cancelled blocks and blocks without time are left out', () {
    final data = build([
      block('gone', 'work', at(13), at(14), status: BlockStatus.cancelled),
      const Block(id: 'none', categoryId: 'work', title: 'none', plannedDurationMinutes: 30),
    ]);
    expect(data.items, isEmpty);
    expect(data.arcs, isEmpty);
  });

  test('a block over the ring boundary becomes two arcs', () {
    final data = build([block('long', 'work', at(15), at(17))]);
    expect(data.arcs.map((a) => a.ring), [0, 1]);
    expect(data.arcs.every((a) => a.itemId == 'block:long'), isTrue);
  });

  test('overlapping items share lanes, others keep the full band', () {
    final data = build([
      block('a', 'work', at(9), at(10)),
      block('b', 'study', at(9, 30), at(10, 30)),
      block('c', 'work', at(11), at(12)),
    ]);
    final a = data.itemById('block:a')!;
    final b = data.itemById('block:b')!;
    final c = data.itemById('block:c')!;
    expect([a.lane, a.laneCount], [0, 2]);
    expect([b.lane, b.laneCount], [1, 2]);
    expect([c.lane, c.laneCount], [0, 1]);
  });

  test('a running block is live from when it started running', () {
    final data = build([
      block('run', 'work', at(9), at(10),
          status: BlockStatus.active,
          actualStart: at(9),
          runningSince: at(9, 10)),
    ], now: at(9, 30));
    final run = data.itemById('block:run')!;
    expect(run.liveFrom, at(9, 10));
    expect(data.hasLive, isTrue);
  });

  test('commitments appear on the day they occur', () {
    final data = build(
      [],
      commitments: const [
        Commitment(id: 'c', title: 'Class', startMinutes: 600, endMinutes: 660, weekdays: {2}),
      ],
    );
    final item = data.items.single;
    expect(item.kind, ClockItemKind.commitment);
    expect(item.start, at(10));
    expect(item.end, at(11));
  });

  test('the live break is drawn after a completed block', () {
    final data = build([
      block('done', 'work', at(9), at(10),
          status: BlockStatus.completed,
          actualStart: at(9),
          actualEnd: at(10, 20)),
      block('next', 'study', at(11), at(12)),
    ], now: at(10, 25));
    final rest = data.itemById('break')!;
    expect(rest.start, at(10, 20));
    expect(rest.end, at(10, 50));
  });

  test('a running quick session is an arc up to the current minute', () {
    final data = build(
      [],
      quick: QuickSession(startedAt: at(9), runningSince: at(9)),
      now: at(9, 40, 30),
    );
    final quick = data.itemById('quick')!;
    expect(quick.start, at(9));
    expect(quick.end, at(9, 40));
    expect(quick.liveFrom, at(9));
    expect(data.arcs.single.itemId, 'quick');
  });

  test('equal inputs give equal data, changed inputs do not', () {
    final one = build([block('a', 'work', at(9), at(10))]);
    final same = build([block('a', 'work', at(9), at(10))]);
    final moved = build([block('a', 'work', at(9), at(10, 30))]);
    expect(one, same);
    expect(one.hashCode, same.hashCode);
    expect(one == moved, isFalse);
  });
}
