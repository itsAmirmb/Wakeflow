import '../../models/block.dart';
import '../../models/category.dart';
import '../../models/commitment.dart';
import '../../models/plan_slot.dart';
import '../../models/quick_session.dart';
import '../../services/break_state.dart';
import 'clock_geometry.dart';

/// [plan] is a suggestion from the time plan: drawn faintly underneath
/// everything else.
enum ClockItemKind { plan, block, commitment, liveBreak, quick }

/// Something to show on the clock: a planned or finished block, a fixed
/// commitment, the current break, or a running quick session.
class ClockItem {
  final String id;
  final ClockItemKind kind;
  final String title;

  /// Category emoji for blocks.
  final String? icon;
  final String? categoryId;

  /// Position of the category in the full list (its colour); -1 if none.
  final int colorIndex;
  final BlockStatus? status;
  final String? blockId;
  final DateTime start;
  final DateTime end;

  /// While a timer is counting: the moment the running stretch began. The
  /// part from here to "now" is drawn live.
  final DateTime? liveFrom;
  final int lane;
  final int laneCount;

  const ClockItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.start,
    required this.end,
    this.icon,
    this.categoryId,
    this.colorIndex = -1,
    this.status,
    this.blockId,
    this.liveFrom,
    this.lane = 0,
    this.laneCount = 1,
  });

  bool get isLive => liveFrom != null;
  Duration get length => end.difference(start);

  ClockItem withLane(int lane, int laneCount) => ClockItem(
    id: id,
    kind: kind,
    title: title,
    start: start,
    end: end,
    icon: icon,
    categoryId: categoryId,
    colorIndex: colorIndex,
    status: status,
    blockId: blockId,
    liveFrom: liveFrom,
    lane: lane,
    laneCount: laneCount,
  );

  String get signature =>
      '$id|$title|${start.millisecondsSinceEpoch}|${end.millisecondsSinceEpoch}|'
      '${status?.name}|$colorIndex|${liveFrom?.millisecondsSinceEpoch}|'
      '$lane/$laneCount';
}

/// Everything the painter needs, computed once from the day's data and never
/// touched while painting. Two builds from the same inputs are equal.
class ClockData {
  final ClockWindow window;
  final List<ClockItem> items;
  final List<ClockArc> arcs;
  final String signature;

  ClockData._(this.window, this.items, this.arcs)
    : signature =
          '${window.start.millisecondsSinceEpoch}#'
          '${items.map((i) => i.signature).join(';')}';

  static const int maxLanes = 3;

  bool get hasLive => items.any((i) => i.isLive);

  ClockItem? itemById(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is ClockData && other.signature == signature;

  @override
  int get hashCode => signature.hashCode;

  /// The time a block occupies on the clock: what really happened for
  /// finished blocks, the plan for the rest. Null when it has no place.
  static ({DateTime start, DateTime end})? blockInterval(Block b) {
    switch (b.status) {
      case BlockStatus.cancelled:
        return null;
      case BlockStatus.completed:
      case BlockStatus.partial:
      case BlockStatus.skipped:
        final s = b.actualStart ?? b.plannedStart;
        final e = b.actualEnd ?? b.plannedEnd;
        if (s == null || e == null || !e.isAfter(s)) return null;
        return (start: s, end: e);
      case BlockStatus.pending:
      case BlockStatus.paused:
      case BlockStatus.active:
        final ps = b.plannedStart;
        final pe = b.plannedEnd;
        if (ps != null && pe != null && pe.isAfter(ps)) {
          return (start: ps, end: pe);
        }
        final as = b.actualStart;
        if (as != null && b.plannedDurationMinutes > 0) {
          return (
            start: as,
            end: as.add(Duration(minutes: b.plannedDurationMinutes)),
          );
        }
        return null;
    }
  }

  static ClockData build({
    required ClockWindow window,
    required List<Block> blocks,
    required List<Category> categories,
    required List<Commitment> commitments,
    List<PlanSlot> planSlots = const [],
    QuickSession? quick,
    required int bufferMinutes,
    required int longBreakMinutes,
    required DateTime now,
  }) {
    final raw = <ClockItem>[];
    final plan = <ClockItem>[];
    final colorOf = {
      for (var i = 0; i < categories.length; i++) categories[i].id: i,
    };
    final categoryOf = {for (final c in categories) c.id: c};

    for (final o in PlanSlot.occurrencesBetween(
      planSlots,
      window.start,
      window.end,
    )) {
      final category = categoryOf[o.slot.categoryId];
      if (category == null) continue;
      plan.add(
        ClockItem(
          id: 'plan:${o.slot.id}:${o.start.millisecondsSinceEpoch}',
          kind: ClockItemKind.plan,
          title: category.name,
          icon: category.icon,
          categoryId: category.id,
          colorIndex: colorOf[category.id] ?? -1,
          start: o.start,
          end: o.end,
        ),
      );
    }

    for (final b in blocks) {
      final interval = blockInterval(b);
      if (interval == null) continue;
      final running = b.status == BlockStatus.active && b.runningSince != null;
      raw.add(
        ClockItem(
          id: 'block:${b.id}',
          kind: ClockItemKind.block,
          title: b.title,
          icon: categoryOf[b.categoryId]?.icon,
          categoryId: b.categoryId,
          colorIndex: colorOf[b.categoryId] ?? -1,
          status: b.status,
          blockId: b.id,
          start: interval.start,
          end: interval.end,
          liveFrom: running ? b.runningSince : null,
        ),
      );
    }

    for (final slot in Commitment.slotsBetween(
      commitments,
      window.start,
      window.end,
    )) {
      raw.add(
        ClockItem(
          id: 'commitment:${slot.commitment.id}:'
              '${slot.interval.start.millisecondsSinceEpoch}',
          kind: ClockItemKind.commitment,
          title: slot.commitment.title,
          start: slot.interval.start,
          end: slot.interval.end,
        ),
      );
    }

    final rest = BreakState.derive(
      blocks: blocks,
      bufferMinutes: bufferMinutes,
      longBreakMinutes: longBreakMinutes,
      now: now,
    );
    if (rest != null) {
      raw.add(
        ClockItem(
          id: 'break',
          kind: ClockItemKind.liveBreak,
          title: rest.isLong ? 'Long break' : 'Break',
          start: rest.start,
          end: rest.end,
        ),
      );
    }

    if (quick != null) {
      final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
      final end = quick.isRunning
          ? minute
          : quick.startedAt.add(quick.elapsedAt(now));
      raw.add(
        ClockItem(
          id: 'quick',
          kind: ClockItemKind.quick,
          title: 'Quick session',
          start: quick.startedAt,
          end: end.isAfter(quick.startedAt)
              ? end
              : quick.startedAt.add(const Duration(minutes: 1)),
          liveFrom: quick.isRunning ? quick.startedAt : null,
        ),
      );
    }

    // Suggestions sit underneath and never take a lane from real items.
    final items = [...plan, ..._assignLanes(raw)];
    final arcs = <ClockArc>[];
    for (final item in items) {
      for (final span in window.split(item.start, item.end)) {
        arcs.add(
          ClockArc(
            itemId: item.id,
            ring: span.ring,
            startAngle: span.startAngle,
            sweep: span.sweep,
            lane: item.lane,
            laneCount: item.laneCount,
          ),
        );
      }
    }
    return ClockData._(window, items, arcs);
  }

  /// Items that overlap in time share a ring band in lanes. Items that do
  /// not overlap keep the full band. Drawing order: earlier start first.
  static List<ClockItem> _assignLanes(List<ClockItem> raw) {
    final sorted = [...raw]..sort((a, b) {
      final c = a.start.compareTo(b.start);
      return c != 0 ? c : a.end.compareTo(b.end);
    });
    final result = <ClockItem>[];
    final laneEnds = <DateTime>[];
    var cluster = <int>[]; // indexes into [result] sharing a cluster
    var clusterEnd = DateTime.fromMillisecondsSinceEpoch(0);
    var lanes = <int>[];

    void closeCluster() {
      if (cluster.isEmpty) return;
      final count = lanes.fold<int>(0, (m, l) => l > m ? l : m) + 1;
      for (var k = 0; k < cluster.length; k++) {
        result[cluster[k]] = result[cluster[k]].withLane(lanes[k], count);
      }
      cluster = <int>[];
      lanes = <int>[];
      laneEnds.clear();
    }

    for (final item in sorted) {
      if (cluster.isNotEmpty && !item.start.isBefore(clusterEnd)) {
        closeCluster();
      }
      var lane = laneEnds.indexWhere((e) => !e.isAfter(item.start));
      if (lane == -1) {
        lane = laneEnds.length;
        laneEnds.add(item.end);
      } else {
        laneEnds[lane] = item.end;
      }
      if (lane >= maxLanes) lane = maxLanes - 1;
      if (cluster.isEmpty || item.end.isAfter(clusterEnd)) {
        clusterEnd = item.end;
      }
      cluster.add(result.length);
      lanes.add(lane);
      result.add(item);
    }
    closeCluster();
    return result;
  }
}
