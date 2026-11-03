import 'package:flutter/material.dart';

import '../models/block.dart';
import '../models/category.dart';

/// What the editor sheet decided. Null (sheet dismissed) means no change.
sealed class BlockEditResult {
  const BlockEditResult();
}

class BlockSaved extends BlockEditResult {
  final Block block;
  const BlockSaved(this.block);
}

class BlockDeleted extends BlockEditResult {
  const BlockDeleted();
}

/// Bottom sheet to correct a finished block's start/end (or delete it), or,
/// when [block] is null, to log a finished block by hand.
Future<BlockEditResult?> showBlockEditor(
  BuildContext context, {
  Block? block,
  required List<Category> categories,
  required DateTime now,
}) => showModalBottomSheet<BlockEditResult>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _BlockEditor(block: block, categories: categories, now: now),
);

class _BlockEditor extends StatefulWidget {
  final Block? block;
  final List<Category> categories;
  final DateTime now;

  const _BlockEditor({
    required this.block,
    required this.categories,
    required this.now,
  });

  @override
  State<_BlockEditor> createState() => _BlockEditorState();
}

class _BlockEditorState extends State<_BlockEditor> {
  late TimeOfDay _start;
  late TimeOfDay _end;
  late String _categoryId;
  String? _error;

  Block? get _block => widget.block;

  @override
  void initState() {
    super.initState();
    final existing = _block;
    if (existing != null) {
      final start = existing.actualStart ?? existing.plannedStart ?? widget.now;
      final end =
          existing.actualEnd ??
          start.add(Duration(seconds: existing.recordedSeconds));
      _start = TimeOfDay.fromDateTime(start);
      _end = TimeOfDay.fromDateTime(end);
      _categoryId = existing.categoryId;
    } else {
      _start = TimeOfDay.fromDateTime(
        widget.now.subtract(const Duration(minutes: 30)),
      );
      _end = TimeOfDay.fromDateTime(widget.now);
      _categoryId = widget.categories.first.id;
    }
  }

  /// A time of day as a moment: on the original block's day when editing,
  /// otherwise the latest such moment that is not in the future.
  DateTime _resolveStart() {
    final anchor = _block?.actualStart ?? _block?.plannedStart ?? widget.now;
    var start = DateTime(
      anchor.year,
      anchor.month,
      anchor.day,
      _start.hour,
      _start.minute,
    );
    if (_block == null && start.isAfter(widget.now)) {
      start = start.subtract(const Duration(days: 1));
    }
    return start;
  }

  /// The end is the first moment after the start with the chosen time, so a
  /// block can run past midnight.
  DateTime _resolveEnd(DateTime start) {
    var end = DateTime(
      start.year,
      start.month,
      start.day,
      _end.hour,
      _end.minute,
    );
    if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
    return end;
  }

  Future<void> _pick(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _start : _end,
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _start = picked;
      } else {
        _end = picked;
      }
      _error = null;
    });
  }

  void _save() {
    final start = _resolveStart();
    final end = _resolveEnd(start);
    if (end.difference(start).inMinutes < 1) {
      setState(() => _error = 'The block must last at least a minute.');
      return;
    }
    if (end.isAfter(widget.now)) {
      setState(() => _error = 'The end time cannot be in the future.');
      return;
    }
    final existing = _block;
    if (existing == null) {
      final category = widget.categories.firstWhere((c) => c.id == _categoryId);
      Navigator.pop(
        context,
        BlockSaved(
          Block.manual(
            categoryId: category.id,
            title: category.name,
            start: start,
            end: end,
          ),
        ),
      );
      return;
    }
    // Only what really happened changes; the original plan stays as it was.
    Navigator.pop(
      context,
      BlockSaved(
        existing.copyWith(
          actualStart: start,
          actualEnd: end,
          accumulatedSeconds: end.difference(start).inSeconds,
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this block?'),
        content: const Text('Its recorded time will be removed from today.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.pop(context, const BlockDeleted());
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing = _block;
    final start = _resolveStart();
    final minutes = _resolveEnd(start).difference(start).inMinutes;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            existing == null ? 'Add a finished block' : existing.title,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (existing == null)
            DropdownButtonFormField<String>(
              value: _categoryId,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final c in widget.categories)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _categoryId = value);
              },
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: Text('Start ${_start.format(context)}'),
                  onPressed: () => _pick(true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.stop),
                  label: Text('End ${_end.format(context)}'),
                  onPressed: () => _pick(false),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error ?? 'Duration: $minutes min',
              style: TextStyle(
                color: _error == null
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (existing != null)
                TextButton.icon(
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete'),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: _delete,
                ),
              const Spacer(),
              FilledButton(onPressed: _save, child: const Text('Save')),
            ],
          ),
        ],
      ),
    );
  }
}
