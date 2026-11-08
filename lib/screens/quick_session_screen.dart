import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/block.dart';
import '../models/category.dart';
import '../models/quick_session.dart';
import '../services/active_day.dart';
import '../services/database_service.dart';

/// Quick start: the timer runs first, the category is asked at the end. The
/// result is a normal finished block, so stats, credit, history and
/// checkpoints treat it like any planned one.
///
/// Pops with a short message to show (or null when nothing was saved).
class QuickSessionScreen extends StatefulWidget {
  const QuickSessionScreen({super.key});

  @override
  State<QuickSessionScreen> createState() => _QuickSessionScreenState();
}

class _QuickSessionScreenState extends State<QuickSessionScreen> {
  final _db = DatabaseService.instance;
  QuickSession? _session;
  String? _error;
  Timer? _ticker;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _session?.isRunning == true) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// Resumes the saved session, or starts a new one this very moment.
  Future<void> _open() async {
    try {
      var session = await _db.getQuickSession();
      if (session == null) {
        final now = DateTime.now();
        session = QuickSession(startedAt: now, runningSince: now);
        await _db.saveQuickSession(session);
      }
      if (mounted) setState(() => _session = session);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start the timer.');
    }
  }

  Future<void> _togglePause() async {
    final session = _session;
    if (session == null || _busy) return;
    final now = DateTime.now();
    final next = session.isRunning ? session.paused(now) : session.resumed(now);
    setState(() => _session = next);
    try {
      await _db.saveQuickSession(next);
    } catch (_) {
      _snack('Could not save the change.');
    }
  }

  Future<void> _discard() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this session?'),
        content: const Text('The time will not be saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _db.discardQuickSession();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      _snack('Could not discard the session.');
    }
  }

  /// Stop: freeze the time now, then ask what it was.
  Future<void> _stop() async {
    final session = _session;
    if (session == null || _busy) return;
    final at = DateTime.now();
    final seconds = session.elapsedAt(at).inSeconds;
    if (seconds < 60) {
      _snack('Under a minute: keep going, or discard it.');
      return;
    }
    // Stop counting while the question is open.
    final frozen = session.isRunning ? session.paused(at) : session;
    setState(() => _session = frozen);
    unawaited(_db.saveQuickSession(frozen).catchError((_) {}));

    List<Category> categories;
    try {
      categories = (await _db.getCategories()).where((c) => c.enabled).toList();
    } catch (_) {
      _snack('Could not load categories.');
      return;
    }
    if (!mounted) return;
    if (categories.isEmpty) {
      _snack('Add a category in Settings first.');
      return;
    }
    final chosen = await showModalBottomSheet<Category>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _CategoryPicker(
        categories: categories,
        minutes: seconds ~/ 60,
      ),
    );
    if (chosen == null || !mounted) return; // still paused; can resume/stop
    await _save(frozen, chosen, at);
  }

  Future<void> _save(QuickSession session, Category category, DateTime end) async {
    setState(() => _busy = true);
    try {
      final seconds = session.elapsedAt(end).inSeconds;
      final block = Block.manual(
        categoryId: category.id,
        title: category.name,
        start: session.startedAt,
        end: end,
        recordedSeconds: seconds,
      );
      final day = await ActiveDay.resolve(_db, session.startedAt);
      await _db.finishQuickSession(day, block);
      if (mounted) {
        Navigator.pop(
          context,
          'Saved ${seconds ~/ 60} min to ${category.name}',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _snack('Could not save. Your timer is still here.');
      }
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  static String _format(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final session = _session;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quick session'),
        actions: [
          if (session != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Discard session',
              onPressed: _busy ? null : _discard,
            ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : session == null
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Semantics(
                    liveRegion: false,
                    label: 'Elapsed ${_format(session.elapsedAt(DateTime.now()))}',
                    child: Text(
                      _format(session.elapsedAt(DateTime.now())),
                      style: text.displayLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: session.isRunning
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Started at ${TimeOfDay.fromDateTime(session.startedAt).format(context)}'
                    '${session.isRunning ? '' : ' · paused'}',
                    style: text.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Pick what it was when you stop.',
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 32),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _togglePause,
                        icon: Icon(session.isRunning ? Icons.pause : Icons.play_arrow),
                        label: Text(session.isRunning ? 'Pause' : 'Resume'),
                      ),
                      const SizedBox(width: 16),
                      FilledButton.icon(
                        onPressed: _busy ? null : _stop,
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// "What was this?": one tap on a category saves the session to it.
class _CategoryPicker extends StatelessWidget {
  final List<Category> categories;
  final int minutes;

  const _CategoryPicker({required this.categories, required this.minutes});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
            child: Text(
              'What was this? ($minutes min)',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in categories)
                  ListTile(
                    leading: Text(c.icon, style: const TextStyle(fontSize: 22)),
                    title: Text(c.name),
                    onTap: () => Navigator.pop(context, c),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
