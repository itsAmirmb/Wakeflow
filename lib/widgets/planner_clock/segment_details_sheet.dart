import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/block.dart';
import 'clock_model.dart';

/// What the user can do from the details sheet. Null callbacks hide the
/// matching action.
class SegmentActions {
  final VoidCallback? openToday;
  final VoidCallback? openQuick;
  final VoidCallback? editTimes;
  final VoidCallback? openPlan;

  const SegmentActions({
    this.openToday,
    this.openQuick,
    this.editTimes,
    this.openPlan,
  });
}

String statusLabel(ClockItem item) {
  switch (item.kind) {
    case ClockItemKind.plan:
      return 'Suggested';
    case ClockItemKind.commitment:
      return 'Commitment';
    case ClockItemKind.liveBreak:
      return 'Break';
    case ClockItemKind.quick:
      return item.isLive ? 'Running' : 'Paused';
    case ClockItemKind.block:
      return switch (item.status) {
        BlockStatus.pending || null => 'Planned',
        BlockStatus.active => 'Running',
        BlockStatus.paused => 'Paused',
        BlockStatus.completed => 'Completed',
        BlockStatus.partial => 'Partial',
        BlockStatus.skipped => 'Skipped',
        BlockStatus.cancelled => 'Cancelled',
      };
  }
}

String formatDuration(Duration d) {
  final minutes = d.inMinutes;
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h h';
  return '$h h $m min';
}

Future<void> showSegmentDetails({
  required BuildContext context,
  required ClockItem item,
  required String? categoryName,
  required DateTime Function() clock,
  required SegmentActions actions,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => SegmentDetailsSheet(
      item: item,
      categoryName: categoryName,
      clock: clock,
      actions: actions,
    ),
  );
}

class SegmentDetailsSheet extends StatefulWidget {
  final ClockItem item;
  final String? categoryName;
  final DateTime Function() clock;
  final SegmentActions actions;

  const SegmentDetailsSheet({
    super.key,
    required this.item,
    required this.categoryName,
    required this.clock,
    required this.actions,
  });

  @override
  State<SegmentDetailsSheet> createState() => _SegmentDetailsSheetState();
}

class _SegmentDetailsSheetState extends State<SegmentDetailsSheet> {
  Timer? _timer;
  late DateTime _now = widget.clock();

  @override
  void initState() {
    super.initState();
    if (widget.item.isLive) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _now = widget.clock());
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _time(DateTime t) => MaterialLocalizations.of(
    context,
  ).formatTimeOfDay(TimeOfDay.fromDateTime(t));

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final theme = Theme.of(context);
    final a = widget.actions;
    final rows = <(String, String)>[
      ('Time', '${_time(item.start)} – ${_time(item.end)}'),
      ('Duration', formatDuration(item.length)),
      if (widget.categoryName != null) ('Category', widget.categoryName!),
    ];
    if (item.isLive) {
      final elapsed = _now.difference(item.liveFrom!);
      rows.add(('Elapsed', formatDuration(elapsed)));
      if (item.kind == ClockItemKind.block) {
        final left = item.end.difference(_now);
        rows.add(
          left.isNegative
              ? ('Over by', formatDuration(-left))
              : ('Remaining', formatDuration(left)),
        );
      }
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (item.icon != null) ...[
                  Text(item.icon!, style: const TextStyle(fontSize: 24)),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    item.title,
                    style: theme.textTheme.titleLarge,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Chip(label: Text(statusLabel(item))),
              ],
            ),
            const SizedBox(height: 12),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(row.$1, style: theme.textTheme.bodyMedium),
                    Text(row.$2, style: theme.textTheme.bodyLarge),
                  ],
                ),
              ),
            if (a.openToday != null ||
                a.openQuick != null ||
                a.editTimes != null ||
                a.openPlan != null) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (a.openToday != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        a.openToday!();
                      },
                      icon: const Icon(Icons.timer_outlined),
                      label: Text(
                        item.isLive || item.status == BlockStatus.paused
                            ? 'Open timer'
                            : 'Open in Today',
                      ),
                    ),
                  if (a.openQuick != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        a.openQuick!();
                      },
                      icon: const Icon(Icons.bolt),
                      label: const Text('Open quick session'),
                    ),
                  if (a.openPlan != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        a.openPlan!();
                      },
                      icon: const Icon(Icons.edit_calendar_outlined),
                      label: const Text('Edit time plan'),
                    ),
                  if (a.editTimes != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        a.editTimes!();
                      },
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Edit'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
