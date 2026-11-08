import 'package:flutter/material.dart';

/// A block is counting and a quick session is about to start or resume:
/// ask before pausing the block. True = pause it and go on.
Future<bool> confirmPauseRunningBlock(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('A block is running'),
        content: Text(
          '"$title" is counting. Only one timer can run at a time. '
          'Pause it and start the quick session?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Pause and continue'),
          ),
        ],
      ),
    ) ??
    false;

/// A quick session is counting and a block is about to start. True = open
/// the quick session (to stop or pause it first).
Future<bool> confirmOpenQuickSession(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('A quick session is running'),
        content: const Text(
          'Only one timer can run at a time. Pause or stop the quick '
          'session first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open quick session'),
          ),
        ],
      ),
    ) ??
    false;
