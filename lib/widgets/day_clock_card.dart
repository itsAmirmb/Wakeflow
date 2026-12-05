import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../models/block.dart';
import '../models/category.dart';
import '../models/commitment.dart';
import '../models/plan_slot.dart';
import '../models/quick_session.dart';
import '../screens/block_editor_sheet.dart';
import '../screens/time_plan_screen.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';
import 'planner_clock/circular_planner.dart';

/// The planner clock for any one day: what was done, the suggested time plan
/// and fixed commitments. Works for past and future days, with or without
/// activity. Only today shows the hand.
///
/// Blocks and categories come from the parent when it already has them
/// (day detail), otherwise they are loaded here.
class DayClockCard extends StatefulWidget {
  /// yyyy-MM-dd of the logical day.
  final String day;
  final String today;
  final String? title;
  final List<Block>? blocks;
  final List<Category>? categories;

  /// Called after the card changed a block, so the parent can reload.
  final VoidCallback? onChanged;

  const DayClockCard({
    super.key,
    required this.day,
    required this.today,
    this.title,
    this.blocks,
    this.categories,
    this.onChanged,
  });

  @override
  State<DayClockCard> createState() => _DayClockCardState();
}

class _Loaded {
  final List<Block> blocks;
  final List<Category> categories;
  final List<Commitment> commitments;
  final List<PlanSlot> planSlots;
  final QuickSession? quick;
  final AppSettings settings;

  const _Loaded({
    required this.blocks,
    required this.categories,
    required this.commitments,
    required this.planSlots,
    required this.quick,
    required this.settings,
  });
}

class _DayClockCardState extends State<DayClockCard> {
  late Future<_Loaded> _future = _load();

  bool get _isToday => widget.day == widget.today;

  Future<_Loaded> _load() async {
    final db = DatabaseService.instance;
    final blocks = widget.blocks ?? await db.getBlocksForDay(widget.day);
    final categories = widget.categories ?? await db.getCategories();
    QuickSession? quick;
    if (_isToday) {
      try {
        quick = await db.getQuickSession();
      } catch (_) {}
    }
    return _Loaded(
      blocks: blocks,
      categories: categories,
      commitments: await db.getCommitments(),
      planSlots: await db.getPlanSlots(),
      quick: quick,
      settings: await db.getSettings(),
    );
  }

  @override
  void didUpdateWidget(DayClockCard old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) {
      _future = _load();
    } else if (old.blocks != widget.blocks ||
        old.categories != widget.categories) {
      // The parent reloaded: keep the same extras but use its new blocks.
      _future = _load();
    }
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _edit(Block block, List<Category> categories) async {
    final result = await showBlockEditor(
      context,
      block: block,
      categories: categories,
      now: DateTime.now(),
    );
    if (result == null || !mounted) return;
    try {
      final db = DatabaseService.instance;
      switch (result) {
        case BlockSaved(block: final updated):
          await db.updateBlock(widget.day, updated);
        case BlockDeleted():
          await db.deleteBlock(block.id);
          unawaited(
            NotificationService.instance
                .cancelForBlock(block.id)
                .catchError((_) {}),
          );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the change.')),
        );
      }
      return;
    }
    if (widget.onChanged != null) {
      widget.onChanged!();
    } else if (mounted) {
      _reload();
    }
  }

  Future<void> _openPlan() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (context) => const TimePlanScreen()),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Loaded>(
      future: _future,
      builder: (context, snapshot) {
        final side = math.min(MediaQuery.sizeOf(context).width - 32, 420.0);
        if (snapshot.hasError) {
          return SizedBox(
            height: side,
            child: Center(
              child: TextButton(
                onPressed: _reload,
                child: const Text('Could not load the clock. Retry'),
              ),
            ),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return SizedBox(
            height: side,
            child: const Center(child: CircularProgressIndicator()),
          );
        }
        final date = DateTime.parse(widget.day);
        final start = DateTime(
          date.year,
          date.month,
          date.day,
          0,
          data.settings.dayResetMinutes,
        );
        return SizedBox(
          height: side,
          child: CircularPlanner(
            // A new day is a new clock, not an animation of the old one.
            key: ValueKey(widget.day),
            windowStart: start,
            blocks: data.blocks,
            categories: data.categories,
            commitments: data.commitments,
            planSlots: data.planSlots,
            quick: data.quick,
            bufferMinutes: data.settings.bufferMinutes,
            longBreakMinutes: data.settings.longBreakMinutes,
            showNow: _isToday,
            // Other days are static: any fixed time after the window works.
            clock: _isToday
                ? DateTime.now
                : () => start.add(const Duration(days: 2)),
            hubLabel: widget.title ?? widget.day,
            onEditBlock: (block) => _edit(block, data.categories),
            onOpenPlan: _openPlan,
          ),
        );
      },
    );
  }
}
