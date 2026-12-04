import 'package:flutter/material.dart';

import '../models/category.dart';
import '../models/commitment.dart';
import '../models/plan_slot.dart';
import 'category_timeline_bar.dart';

class PlanSlotEditResult {
  final PlanSlot? saved;
  final bool deleted;

  const PlanSlotEditResult({this.saved, this.deleted = false});
}

/// Bottom sheet to add, edit or delete a time-plan slot. [others] are the
/// other slots, used to refuse two suggestions that overlap.
Future<PlanSlotEditResult?> showPlanSlotEditor(
  BuildContext context, {
  required List<Category> categories,
  required List<PlanSlot> others,
  PlanSlot? existing,
  int presetWeekday = 1,
}) {
  return showModalBottomSheet<PlanSlotEditResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _PlanSlotForm(
      categories: categories,
      others: others,
      existing: existing,
      presetWeekday: presetWeekday,
    ),
  );
}

class _PlanSlotForm extends StatefulWidget {
  final List<Category> categories;
  final List<PlanSlot> others;
  final PlanSlot? existing;
  final int presetWeekday;

  const _PlanSlotForm({
    required this.categories,
    required this.others,
    required this.existing,
    required this.presetWeekday,
  });

  @override
  State<_PlanSlotForm> createState() => _PlanSlotFormState();
}

class _PlanSlotFormState extends State<_PlanSlotForm> {
  String? _categoryId;
  late int _start;
  late int _end;
  late Set<int> _weekdays;
  String? _error;

  @override
  void initState() {
    super.initState();
    final s = widget.existing;
    _categoryId = s?.categoryId;
    _start = s?.startMinutes ?? 9 * 60;
    _end = s?.endMinutes ?? 11 * 60;
    _weekdays = s != null ? {...s.weekdays} : {widget.presetWeekday};
  }

  Future<void> _pickTime({required bool start}) async {
    final value = start ? _start : _end;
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
        final length = PlanSlot(
          id: '',
          categoryId: '',
          startMinutes: _start,
          endMinutes: _end,
        ).durationMinutes;
        _start = minutes;
        _end = (minutes + (length == 0 ? 60 : length)) % (24 * 60);
      } else {
        _end = minutes;
      }
    });
  }

  void _submit() {
    String? error;
    final id =
        widget.existing?.id ?? 'plan_${DateTime.now().microsecondsSinceEpoch}';
    final slot = PlanSlot(
      id: id,
      categoryId: _categoryId ?? '',
      startMinutes: _start,
      endMinutes: _end,
      weekdays: _weekdays,
    );
    if (_categoryId == null) {
      error = 'Pick a category';
    } else if (_start == _end) {
      error = 'The start and the end must differ';
    } else if (_weekdays.isEmpty) {
      error = 'Pick at least one weekday';
    } else if (widget.others.any((o) => o.id != id && o.overlaps(slot))) {
      error = 'This overlaps another slot on the same day';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, PlanSlotEditResult(saved: slot));
  }

  @override
  Widget build(BuildContext context) {
    final first = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    final weekdayOrder = [
      for (var i = 0; i < 7; i++) (first + i) % 7 == 0 ? 7 : (first + i) % 7,
    ];
    final nextDay = _end <= _start;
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
              widget.existing == null ? 'New time slot' : 'Edit time slot',
              style: Theme.of(context).textTheme.titleLarge,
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
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickTime(start: true),
                    icon: const Icon(Icons.schedule),
                    label: Text('From ${Commitment.hm(_start)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickTime(start: false),
                    icon: const Icon(Icons.schedule),
                    label: Text(
                      'To ${Commitment.hm(_end)}${nextDay ? ' (+1)' : ''}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.existing != null)
                  TextButton.icon(
                    onPressed: () => Navigator.pop(
                      context,
                      const PlanSlotEditResult(deleted: true),
                    ),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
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
