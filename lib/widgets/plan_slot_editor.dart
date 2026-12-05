import 'package:flutter/material.dart';

import '../models/category.dart';
import '../models/commitment.dart';
import '../models/plan_slot.dart';
import '../services/week_start.dart';
import 'category_timeline_bar.dart';

/// What the editor returns: the full new set of slots for the entry, or a
/// request to delete the whole entry.
class PlanEntryEditResult {
  final List<PlanSlot>? saved;
  final bool deleted;

  const PlanEntryEditResult({this.saved, this.deleted = false});
}

/// Bottom sheet to add, edit or delete a time-plan entry: one category on
/// some weekdays, with one or more time ranges. [others] are all slots that
/// are not part of this entry, used to refuse overlaps.
Future<PlanEntryEditResult?> showPlanEntryEditor(
  BuildContext context, {
  required List<Category> categories,
  required List<PlanSlot> others,
  PlanEntry? existing,
  int presetWeekday = 1,
}) {
  return showModalBottomSheet<PlanEntryEditResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _PlanEntryForm(
      categories: categories,
      others: others,
      existing: existing,
      presetWeekday: presetWeekday,
    ),
  );
}

class _Range {
  int start;
  int end;
  _Range(this.start, this.end);
}

class _PlanEntryForm extends StatefulWidget {
  final List<Category> categories;
  final List<PlanSlot> others;
  final PlanEntry? existing;
  final int presetWeekday;

  const _PlanEntryForm({
    required this.categories,
    required this.others,
    required this.existing,
    required this.presetWeekday,
  });

  @override
  State<_PlanEntryForm> createState() => _PlanEntryFormState();
}

class _PlanEntryFormState extends State<_PlanEntryForm> {
  String? _categoryId;
  late List<_Range> _ranges;
  late Set<int> _weekdays;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _categoryId = e?.categoryId;
    _ranges = e == null
        ? [_Range(9 * 60, 11 * 60)]
        : [for (final s in e.slots) _Range(s.startMinutes, s.endMinutes)];
    _weekdays = e != null ? {...e.weekdays} : {widget.presetWeekday};
  }

  int _length(_Range r) {
    final d = r.end - r.start;
    return d <= 0 ? d + 24 * 60 : d;
  }

  Future<void> _pickTime(_Range range, {required bool start}) async {
    final value = start ? range.start : range.end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: value ~/ 60, minute: value % 60),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _error = null;
      final minutes = picked.hour * 60 + picked.minute;
      if (start) {
        // Keep the length when the start moves.
        final length = range.start == range.end ? 60 : _length(range);
        range.start = minutes;
        range.end = (minutes + length) % (24 * 60);
      } else {
        range.end = minutes;
      }
    });
  }

  void _addRange() {
    setState(() {
      _error = null;
      final last = _ranges.isEmpty ? null : _ranges.last;
      final start = last == null ? 9 * 60 : last.end;
      _ranges.add(_Range(start, (start + 60) % (24 * 60)));
    });
  }

  PlanSlot _slotFor(_Range r, String id) => PlanSlot(
    id: id,
    categoryId: _categoryId ?? '',
    startMinutes: r.start,
    endMinutes: r.end,
    weekdays: _weekdays,
  );

  void _submit() {
    final existing = widget.existing;
    final slots = [
      for (var i = 0; i < _ranges.length; i++)
        _slotFor(
          _ranges[i],
          i < (existing?.slots.length ?? 0)
              ? existing!.slots[i].id
              : 'plan_${DateTime.now().microsecondsSinceEpoch}_$i',
        ),
    ];
    String? error;
    if (_categoryId == null) {
      error = 'Pick a category';
    } else if (_weekdays.isEmpty) {
      error = 'Pick at least one weekday';
    } else if (slots.isEmpty) {
      error = 'Add at least one time range';
    } else if (slots.any((s) => s.startMinutes == s.endMinutes)) {
      error = 'A range\'s start and end must differ';
    } else if (_overlapsWithin(slots)) {
      error = 'Two of these ranges overlap';
    } else if (slots.any((s) => widget.others.any((o) => o.overlaps(s)))) {
      error = 'A range overlaps another slot on the same day';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    slots.sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
    Navigator.pop(context, PlanEntryEditResult(saved: slots));
  }

  bool _overlapsWithin(List<PlanSlot> slots) {
    for (var i = 0; i < slots.length; i++) {
      for (var j = i + 1; j < slots.length; j++) {
        if (slots[i].overlaps(slots[j])) return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekdayOrder = WeekStart.order(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.existing == null ? 'New time plan' : 'Edit time plan',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (var i = 0; i < widget.categories.length; i++)
                  ChoiceChip(
                    avatar: CircleAvatar(
                      backgroundColor: categoryColor(i),
                      radius: 6,
                    ),
                    label: Text(
                      '${widget.categories[i].icon} ${widget.categories[i].name}',
                    ),
                    selected: _categoryId == widget.categories[i].id,
                    onSelected: (_) => setState(() {
                      _categoryId = widget.categories[i].id;
                      _error = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _ranges.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickTime(_ranges[i], start: true),
                        icon: const Icon(Icons.schedule),
                        label: Text('From ${Commitment.hm(_ranges[i].start)}'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickTime(_ranges[i], start: false),
                        icon: const Icon(Icons.schedule),
                        label: Text(
                          'To ${Commitment.hm(_ranges[i].end)}'
                          '${_ranges[i].end <= _ranges[i].start ? ' (+1)' : ''}',
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove this range',
                      onPressed: _ranges.length > 1
                          ? () => setState(() {
                              _ranges.removeAt(i);
                              _error = null;
                            })
                          : null,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _addRange,
                icon: const Icon(Icons.add),
                label: const Text('Add another time range'),
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                for (final day in weekdayOrder)
                  FilterChip(
                    label: Text(Commitment.weekdayNames[day]!),
                    selected: _weekdays.contains(day),
                    onSelected: (on) => setState(() {
                      on ? _weekdays.add(day) : _weekdays.remove(day);
                      _error = null;
                    }),
                  ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.existing != null)
                  TextButton.icon(
                    onPressed: () => Navigator.pop(
                      context,
                      const PlanEntryEditResult(deleted: true),
                    ),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete'),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                  ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _submit, child: const Text('Save')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
