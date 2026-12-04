

import 'package:flutter/material.dart';

import '../models/category.dart';
import '../models/commitment.dart';
import '../models/plan_slot.dart';
import '../services/database_service.dart';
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

  Future<void> _edit(PlanSlot? existing) async {
    if (_categories.isEmpty) {
      _snack('Add a category first.');
      return;
    }
    final result = await showPlanSlotEditor(
      context,
      categories: _categories,
      others: _slots ?? const [],
      existing: existing,
      presetWeekday: _weekday,
    );
    if (result == null || !mounted) return;
    try {
      final db = DatabaseService.instance;
      if (result.deleted && existing != null) {
        await db.deletePlanSlot(existing.id);
      } else if (result.saved != null) {
        await db.savePlanSlot(result.saved!);
      }
    } catch (_) {
      _snack('Could not save the change.');
    }
    await _load();
  }

  String _range(PlanSlot s) =>
      '${Commitment.hm(s.startMinutes)}–${Commitment.hm(s.endMinutes)}'
      '${s.endsNextDay ? ' (+1)' : ''}';

  String _length(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h $m min';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    final weekdayOrder = [
      for (var i = 0; i < 7; i++) (first + i) % 7 == 0 ? 7 : (first + i) % 7,
    ];
    final slots = _slots;
    final today = [
      if (slots != null)
        for (final s in slots)
          if (s.weekdays.contains(_weekday)) s,
    ]..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    final total = today.fold<int>(0, (sum, s) => sum + s.durationMinutes);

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

  Widget _tile(PlanSlot s) {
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
        subtitle: Text('${_range(s)} · ${_length(s.durationMinutes)}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _edit(s),
      ),
    );
  }
}
