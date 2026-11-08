import 'dart:async';

import 'package:flutter/material.dart';

import '../models/category.dart';
import '../models/category_note.dart';
import '../services/database_service.dart';
import '../services/note_context.dart';
import '../widgets/category_editor.dart';
import '../widgets/category_timeline_bar.dart';
import 'category_notes_screen.dart';

/// Everything about categories in one place: switch them on or off, change
/// their share, order, block size and notes, add or delete. Reachable from
/// Home (and from Quick start's "What was this?" list).
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({
    super.key,
    this.loadCategories,
    this.persistCategory,
    this.createCategory,
    this.deleteCategory,
  });

  final Future<List<Category>> Function()? loadCategories;
  final Future<void> Function(Category)? persistCategory;
  final Future<void> Function(Category)? createCategory;
  final Future<void> Function(String id)? deleteCategory;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  List<Category>? _categories;
  Map<String, NoteStats> _noteStats = const {};
  bool _saving = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loadError = null);
    try {
      final categories =
          await (widget.loadCategories ??
              DatabaseService.instance.getCategories)();
      var noteStats = <String, NoteStats>{};
      try {
        noteStats = await _loadNoteStats();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _noteStats = noteStats;
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = 'Could not load categories.');
    }
  }

  Future<Map<String, NoteStats>> _loadNoteStats() async {
    final noteContext = await loadNoteContext(DatabaseService.instance);
    return DatabaseService.instance.getNoteStats(
      today: noteContext.today,
      keepAcrossDays: noteContext.keepAcrossDays,
    );
  }

  Future<void> _openNotes(Category category) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CategoryNotesScreen(category: category),
      ),
    );
    try {
      final stats = await _loadNoteStats();
      if (mounted) setState(() => _noteStats = stats);
    } catch (_) {}
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveCategory(Category category) async {
    if (!mounted || _saving) return;
    setState(() => _saving = true);
    try {
      await (widget.persistCategory ?? DatabaseService.instance.updateCategory)(
        category,
      );
      if (!mounted) return;
      setState(() {
        _categories = _categories!
            .map((c) => c.id == category.id ? category : c)
            .toList();
      });
    } catch (_) {
      _showError('Could not save category. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Persists a new time split from the timeline bar (only changed rows).
  Future<void> _saveSplit(List<Category> updated) async {
    final current = _categories;
    if (!mounted || _saving || current == null) return;
    final before = {for (final c in current) c.id: c.percentage};
    final changed = updated.where((c) => before[c.id] != c.percentage).toList();
    if (changed.isEmpty) return;
    setState(() {
      _saving = true;
      _categories = List<Category>.of(updated);
    });
    try {
      final persist =
          widget.persistCategory ?? DatabaseService.instance.updateCategory;
      for (final category in changed) {
        await persist(category);
      }
    } catch (_) {
      _showError('Could not save the time split. Please try again.');
      unawaited(_load());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Moves a category and saves the new order. Order is stored as priority
  /// (1 = first), the same way the Start Day screen does.
  Future<void> _reorderCategories(int oldIndex, int newIndex) async {
    final current = _categories;
    if (!mounted || _saving || current == null) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex == oldIndex) return;
    final moved = [...current];
    moved.insert(newIndex, moved.removeAt(oldIndex));
    final reordered = [
      for (var i = 0; i < moved.length; i++) moved[i].copyWith(priority: i + 1),
    ];
    final before = {for (final c in current) c.id: c.priority};
    final changed = reordered.where((c) => before[c.id] != c.priority).toList();
    setState(() {
      _saving = true;
      _categories = reordered;
    });
    try {
      final persist =
          widget.persistCategory ?? DatabaseService.instance.updateCategory;
      for (final category in changed) {
        await persist(category);
      }
    } catch (_) {
      _showError('Could not save the new order. Please try again.');
      unawaited(_load());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addCategory() async {
    final categories = _categories;
    if (categories == null || _saving) return;
    final created = await showDialog<Category>(
      context: context,
      builder: (_) => _NewCategoryDialog(existing: categories),
    );
    if (created == null || !mounted) return;
    setState(() => _saving = true);
    try {
      await (widget.createCategory ?? DatabaseService.instance.saveCategory)(
        created,
      );
      if (!mounted) return;
      setState(() => _categories = [...categories, created]);
    } catch (_) {
      _showError('Could not add the category. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteCategory(Category category) async {
    final categories = _categories;
    if (categories == null || _saving) return;
    // Routines need at least one enabled category to plan with.
    final othersEnabled = categories.any(
      (c) => c.id != category.id && c.enabled,
    );
    if (!othersEnabled) {
      _showError('Keep at least one other enabled category.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${category.name}?'),
        content: const Text(
          'Past days keep their history and stats. Blocks already planned '
          'today stay until you Distill or re-plan at a checkpoint. '
          'To keep the category but stop planning it, switch it off instead.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await (widget.deleteCategory ?? DatabaseService.instance.deleteCategory)(
        category.id,
      );
      if (!mounted) return;
      setState(
        () => _categories = categories.where((c) => c.id != category.id).toList(),
      );
    } catch (_) {
      _showError('Could not delete the category. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = _categories;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Categories'),
        actions: [
          IconButton(
            tooltip: 'Add category',
            onPressed: categories == null ? null : _addCategory,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: categories == null
          ? (_loadError != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_loadError!),
                        TextButton(onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  )
                : const Center(child: CircularProgressIndicator()))
          : AbsorbPointer(
              absorbing: _saving,
              child: ListView(
                children: [
                  if (_saving) const LinearProgressIndicator(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: CategoryTimelineBar(
                      key: const ValueKey('categories-timeline'),
                      categories: categories,
                      onChanged: _saveSplit,
                    ),
                  ),
                  // Drag the handle to reorder; the order is the order of the
                  // blocks.
                  ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    itemCount: categories.length,
                    onReorder: _reorderCategories,
                    itemBuilder: (context, index) {
                      final category = categories[index];
                      return Row(
                        key: ValueKey(category.id),
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: const Padding(
                              padding: EdgeInsets.fromLTRB(12, 8, 4, 8),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                          Expanded(
                            child: CategoryEditorTile(
                              category: category,
                              onChanged: _saveCategory,
                              onDelete: () => _deleteCategory(category),
                              noteCount: _noteStats[category.id]?.total ?? 0,
                              onNotes: () => _openNotes(category),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }
}

/// Name + emoji for a new category; everything else starts at neutral
/// defaults and is tuned in the category's own tile afterwards.
class _NewCategoryDialog extends StatefulWidget {
  final List<Category> existing;

  const _NewCategoryDialog({required this.existing});

  @override
  State<_NewCategoryDialog> createState() => _NewCategoryDialogState();
}

class _NewCategoryDialogState extends State<_NewCategoryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _icon = TextEditingController(text: '📌');

  @override
  void dispose() {
    _name.dispose();
    _icon.dispose();
    super.dispose();
  }

  String? _validateName(String? value) {
    final name = (value ?? '').trim();
    if (name.isEmpty) return 'Enter a name';
    final taken = widget.existing.any(
      (c) => c.name.trim().toLowerCase() == name.toLowerCase(),
    );
    return taken ? 'A category with this name already exists' : null;
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final icon = _icon.text.trim();
    final nextPriority = widget.existing.fold<int>(
          0,
          (max, c) => c.priority > max ? c.priority : max,
        ) +
        1;
    Navigator.pop(
      context,
      Category(
        id: 'cat_${DateTime.now().microsecondsSinceEpoch}',
        name: _name.text.trim(),
        // One emoji only; the row layout assumes a single glyph.
        icon: icon.isEmpty ? '📌' : icon.characters.first,
        percentage: 0.2,
        minimumMinutes: 0,
        blockMinutes: 45,
        priority: nextPriority,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New category'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              autofocus: true,
              maxLength: 24,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: _validateName,
              onFieldSubmitted: (_) => _submit(),
            ),
            TextFormField(
              controller: _icon,
              decoration: const InputDecoration(
                labelText: 'Emoji',
                helperText: 'Optional',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}

