

import 'package:flutter/material.dart';

import '../models/category.dart';
import '../models/commitment.dart';
import '../models/plan_slot.dart';
import '../services/database_service.dart';
import '../services/week_start.dart';
import '../widgets/category_timeline_bar.dart';
import '../widgets/plan_slot_editor.dart';

/// Where the user says what each part of the day is meant for, per weekday.
/// These are suggestions only: they appear faintly on the Home clock and never
/// change the routine.
class TimePlanScreen extends StatefulWidget {
  const TimePlanScreen({super.key});

  @override
  State<TimePlanScreen> createState() => _TimePlanScreenState();
}

class _TimePlanScreenState extends State<TimePlanScreen> {
  List<PlanSlot>? _slots;
  List<Category> _categories = const [];
  bool _failed = false;
  late int _weekday = DateTime.now().weekday;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = DatabaseService.instance;
      final slots = await db.getPlanSlots();
      final categories = await db.getCategories();
      if (!mounted) return;
      setState(() {
        _slots = slots;
        _categories = categories;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _edit(PlanEntry? existing) async {
    if (_categories.isEmpty) {
      _snack('Add a category first.');
      return;
    }
    final oldIds = {for (final s in existing?.slots ?? <PlanSlot>[]) s.id};
    final result = await showPlanEntryEditor(
      context,
      categories: _categories,
      others: [
        for (final s in _slots ?? <PlanSlot>[])
          if (!oldIds.contains(s.id)) s,
      ],
      existing: existing,
      presetWeekday: _weekday,
    );
    if (result == null || !mounted) return;
    try {
      final db = DatabaseService.instance;
      final saved = result.deleted ? <PlanSlot>[] : result.saved ?? const [];
      for (final id in oldIds) {
        if (!saved.any((s) => s.id == id)) await db.deletePlanSlot(id);
      }
      for (final slot in saved) {
        await db.savePlanSlot(slot);
      }
    } catch (_) {
      _snack('Could not save the change.');
    }
    await _load();
  }

  String _ranges(PlanEntry e) => [
    for (final s in e.slots)
      '${Commitment.hm(s.startMinutes)}–${Commitment.hm(s.endMinutes)}'
          '${s.endsNextDay ? ' (+1)' : ''}',
  ].join('  ·  ');

  String _length(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h $m min';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekdayOrder = WeekStart.order(context);
    final slots = _slots;
    final today = [
      if (slots != null)
        for (final e in PlanEntry.group(slots))
          if (e.weekdays.contains(_weekday)) e,
    ];
    final total = today.fold<int>(0, (sum, e) => sum + e.totalMinutes);

    Widget body;
    if (_failed) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not load the time plan.'),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    } else if (slots == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      body = ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final day in weekdayOrder)
                ChoiceChip(
                  label: Text(Commitment.weekdayNames[day]!),
                  selected: _weekday == day,
                  onSelected: (_) => setState(() => _weekday = day),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (today.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'Nothing planned for this day. Tap + to give a part of the '
                'day to a category.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            for (final s in today) _tile(s),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Planned: ${_length(total)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'These are suggestions. They show faintly on the clock; what you '
            'really do is drawn over them in full colour.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Time plan')),
      body: body,
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add time slot',
        onPressed: slots == null ? null : () => _edit(null),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _tile(PlanEntry s) {
    final index = _categories.indexWhere((c) => c.id == s.categoryId);
    final category = index == -1 ? null : _categories[index];
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: index == -1
              ? Theme.of(context).colorScheme.outline
              : categoryColor(index).withValues(alpha: 0.3),
          child: Text(category?.icon ?? '?'),
        ),
        title: Text(category?.name ?? 'Removed category'),
        subtitle: Text('${_ranges(s)}\n${_length(s.totalMinutes)}'),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _edit(s),
      ),
    );
  }
}
