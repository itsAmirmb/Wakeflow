import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../models/block.dart';
import '../../models/category.dart';
import '../../models/commitment.dart';
import '../../models/plan_slot.dart';
import '../../models/quick_session.dart';
import 'clock_geometry.dart';
import 'clock_model.dart';
import 'clock_painter.dart';
import 'segment_details_sheet.dart';

/// The day as two concentric 12-hour rings (see [ClockWindow]). It only shows
/// data it is given; starting, stopping and editing stay with the existing
/// screens, reached through the callbacks.
class CircularPlanner extends StatefulWidget {
  final DateTime windowStart;
  final List<Block> blocks;
  final List<Category> categories;
  final List<Commitment> commitments;
  final List<PlanSlot> planSlots;
  final QuickSession? quick;
  final int bufferMinutes;
  final int longBreakMinutes;

  /// Injectable for tests.
  final DateTime Function() clock;
  /// Each action is hidden in the details sheet when its callback is null.
  final void Function(Block block)? onOpenToday;
  final VoidCallback? onOpenQuick;
  final void Function(Block block)? onEditBlock;

  /// False for a day other than today: no hand, no live fill, no dimming of
  /// the ring that is not "now".
  final bool showNow;

  /// Shown in the hub instead of the time when [showNow] is false.
  final String? hubLabel;

  /// Opens the time plan screen; hides the action when null.
  final VoidCallback? onOpenPlan;

  /// Called with the first data and every time it changes (for the
  /// home-screen widget).
  final void Function(ClockData data)? onData;

  const CircularPlanner({
    super.key,
    required this.windowStart,
    required this.blocks,
    required this.categories,
    required this.commitments,
    required this.quick,
    required this.bufferMinutes,
    required this.longBreakMinutes,
    this.onOpenToday,
    this.onOpenQuick,
    this.onEditBlock,
    this.showNow = true,
    this.hubLabel,
    this.planSlots = const [],
    this.onOpenPlan,
    this.onData,
    this.clock = DateTime.now,
  });

  @override
  State<CircularPlanner> createState() => _CircularPlannerState();
}

class _CircularPlannerState extends State<CircularPlanner>
    with WidgetsBindingObserver {
  late final ValueNotifier<DateTime> _now = ValueNotifier(widget.clock());
  final ValueNotifier<String?> _selected = ValueNotifier(null);
  late ClockData _data = _build();
  Timer? _timer;

  ClockData _build() => ClockData.build(
    window: ClockWindow(widget.windowStart),
    blocks: widget.blocks,
    categories: widget.categories,
    commitments: widget.commitments,
    planSlots: widget.planSlots,
    quick: widget.quick,
    bufferMinutes: widget.bufferMinutes,
    longBreakMinutes: widget.longBreakMinutes,
    now: widget.clock(),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.onData?.call(_data),
    );
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(CircularPlanner old) {
    super.didUpdateWidget(old);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _tick() {
    final t = widget.clock();
    final prev = _now.value;
    // Seconds only matter while something is running; otherwise once a minute.
    if (_data.hasLive || t.minute != prev.minute || t.hour != prev.hour) {
      _now.value = t;
    }
    if (t.minute != prev.minute) _refresh();
  }

  void _refresh() {
    _now.value = widget.clock();
    final next = _build();
    if (next != _data) {
      setState(() => _data = next);
      widget.onData?.call(next);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _now.dispose();
    _selected.dispose();
    super.dispose();
  }

  String _describe(ClockItem item) {
    final loc = MaterialLocalizations.of(context);
    String t(DateTime d) => loc.formatTimeOfDay(TimeOfDay.fromDateTime(d));
    return '${item.title}, ${statusLabel(item)}, ${t(item.start)} to '
        '${t(item.end)}, ${formatDuration(item.length)}';
  }

  Block? _blockOf(ClockItem item) {
    for (final b in widget.blocks) {
      if (b.id == item.blockId) return b;
    }
    return null;
  }

  Future<void> _select(String? id) async {
    _selected.value = id;
    if (id == null) return;
    final item = _data.itemById(id);
    if (item == null) return;
    final block = _blockOf(item);
    final status = item.status;
    final open = block != null &&
        widget.onOpenToday != null &&
        (status == BlockStatus.pending ||
            status == BlockStatus.active ||
            status == BlockStatus.paused);
    final edit = block != null &&
        widget.onEditBlock != null &&
        (status == BlockStatus.completed || status == BlockStatus.partial);
    String? categoryName;
    for (final c in widget.categories) {
      if (c.id == item.categoryId) categoryName = c.name;
    }
    await showSegmentDetails(
      context: context,
      item: item,
      categoryName: categoryName,
      clock: widget.clock,
      actions: SegmentActions(
        openToday: open ? () => widget.onOpenToday!(block) : null,
        openQuick: item.kind == ClockItemKind.quick ? widget.onOpenQuick : null,
        editTimes: edit ? () => widget.onEditBlock!(block) : null,
        openPlan: item.kind == ClockItemKind.plan ? widget.onOpenPlan : null,
      ),
    );
    if (mounted && _selected.value == id) _selected.value = null;
  }

  void _onTap(Offset point, Size size) {
    final hit = ClockHitTester.hitTest(
      point,
      ClockLayout.of(size),
      _data.arcs,
    );
    if (hit == null) {
      _selected.value = null;
    } else {
      _select(hit.itemId);
    }
  }

  ClockItem? _current(DateTime t) {
    for (final item in _data.items) {
      if (item.kind == ClockItemKind.commitment ||
          item.kind == ClockItemKind.plan) {
        continue;
      }
      if (item.isLive || (!t.isBefore(item.start) && t.isBefore(item.end))) {
        return item;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = ClockPalette.of(theme);
    final numeral = (theme.textTheme.labelLarge ?? const TextStyle());
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = math.min(
          constraints.maxWidth,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 420.0,
        );
        final size = Size.square(side);
        return Center(
          child: SizedBox.square(
            dimension: side,
            child: ValueListenableBuilder<String?>(
              valueListenable: _selected,
              builder: (context, selectedId, _) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _onTap(d.localPosition, size),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        size: size,
                        painter: ClockFacePainter(
                          data: _data,
                          palette: palette,
                          selectedId: selectedId,
                          currentRing: widget.showNow
                              ? _data.window.markerRing(_now.value)
                              : -1,
                          numeralStyle: numeral.copyWith(fontSize: side * 0.05),
                          onSemanticTap: _select,
                          describe: _describe,
                        ),
                      ),
                    ),
                    if (widget.showNow)
                      RepaintBoundary(
                        child: CustomPaint(
                          size: size,
                          painter: ClockHandPainter(
                            data: _data,
                            palette: palette,
                            now: _now,
                          ),
                        ),
                      ),
                    IgnorePointer(
                      child: SizedBox.square(
                        dimension: side * 0.34,
                        child: widget.showNow
                            ? _Hub(now: _now, current: _current)
                            : Center(
                                child: Text(
                                  widget.hubLabel ?? '',
                                  textAlign: TextAlign.center,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Hub extends StatelessWidget {
  final ValueListenable<DateTime> now;
  final ClockItem? Function(DateTime) current;

  const _Hub({required this.now, required this.current});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<DateTime>(
      valueListenable: now,
      builder: (context, t, _) {
        final item = current(t);
        final time = MaterialLocalizations.of(
          context,
        ).formatTimeOfDay(TimeOfDay.fromDateTime(t));
        String? sub;
        if (item != null && item.kind == ClockItemKind.block) {
          final left = item.end.difference(t);
          sub = left.isNegative
              ? 'over ${formatDuration(-left)}'
              : '${formatDuration(left)} left';
        } else if (item != null && item.isLive) {
          sub = formatDuration(t.difference(item.liveFrom!));
        }
        return Semantics(
          label: 'Now $time${item == null ? '' : ', ${item.title}'}',
          excludeSemantics: true,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(time, style: theme.textTheme.headlineSmall),
                if (item != null)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      '${item.icon ?? ''} ${item.title}'.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                if (sub != null) Text(sub, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        );
      },
    );
  }
}
