import 'dart:async';

import 'package:flutter/material.dart';

import '../models/alert_style.dart';
import '../models/commitment.dart';
import '../models/app_settings.dart';
import '../services/alarm_sound.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';
import '../services/theme_controller.dart';
import '../services/week_start.dart';
import '../widgets/commitment_editor.dart';
import 'backup_section.dart';
import 'schedule_screen.dart';
import '../services/day_key.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.loadSettings,
    this.persistSettings,
    this.scheduleWakeReminder,
  });

  final Future<AppSettings> Function()? loadSettings;
  final Future<void> Function(AppSettings)? persistSettings;
  final Future<void> Function(int hour, int minute)? scheduleWakeReminder;

  static bool wakeTimeChanged(AppSettings before, AppSettings after) =>
      before.wakeReminderHour != after.wakeReminderHour ||
      before.wakeReminderMinute != after.wakeReminderMinute;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _loaded = false;
  List<Commitment> _commitments = const [];
  AppSettings _settings = const AppSettings();
  AppSettings _persistedSettings = const AppSettings();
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
      final settings =
          await (widget.loadSettings ?? DatabaseService.instance.getSettings)();
      // Commitments are optional extras: a failure here must not block the
      // rest of Settings.
      var commitments = <Commitment>[];
      try {
        commitments = await DatabaseService.instance.getCommitments();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _commitments = commitments;
        _settings = _persistedSettings = settings;
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = 'Could not load settings.');
    }
  }







  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveSettings(AppSettings settings) async {
    if (!mounted || _saving) return;
    final previous = _persistedSettings;
    final reschedule = SettingsScreen.wakeTimeChanged(previous, settings);
    setState(() => _saving = true);
    try {
      try {
        await (widget.persistSettings ?? DatabaseService.instance.saveSettings)(
          settings,
        );
      } catch (_) {
        if (mounted) setState(() => _settings = previous);
        ThemeController.instance.setFromStored(previous.themeMode);
        WeekStart.setting.value = previous.weekStart;
        _showError('Could not save settings. Please try again.');
        return;
      }
      _persistedSettings = settings;
      ThemeController.instance.setFromStored(settings.themeMode);
      WeekStart.setting.value = settings.weekStart;
      if (mounted) setState(() => _settings = settings);
      // A scheduling failure must NOT roll back the UI after a successful DB
      // write. Keep the saved setting and report the partial failure honestly.
      if (reschedule) {
        try {
          final schedule = widget.scheduleWakeReminder;
          if (schedule != null) {
            await schedule(
              settings.wakeReminderHour,
              settings.wakeReminderMinute,
            );
          } else {
            await NotificationService.instance.scheduleWakeReminder(
              hour: settings.wakeReminderHour,
              minute: settings.wakeReminderMinute,
            );
          }
        } catch (_) {
          _showError(
            'Settings saved, but the reminder could not be scheduled. '
            'Check notification permissions and reopen the app to retry.',
          );
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    if (_saving) return;
    ThemeController.instance.mode.value = mode;
    await _saveSettings(
      _settings.copyWith(themeMode: ThemeController.toStored(mode)),
    );
  }







  Future<void> _editCommitment(Commitment? existing) async {
    if (_saving) return;
    final result = await showCommitmentEditor(context, existing: existing);
    if (result == null || !mounted) return;
    setState(() => _saving = true);
    try {
      final db = DatabaseService.instance;
      if (result.deleted && existing != null) {
        await db.deleteCommitment(existing.id);
        if (!mounted) return;
        setState(
          () => _commitments = _commitments
              .where((c) => c.id != existing.id)
              .toList(),
        );
      } else if (result.saved != null) {
        final saved = result.saved!;
        await db.saveCommitment(saved);
        if (!mounted) return;
        setState(
          () => _commitments = [
            ..._commitments.where((c) => c.id != saved.id),
            saved,
          ],
        );
      }
    } catch (_) {
      _showError('Could not save the commitment. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleCommitment(Commitment commitment, bool enabled) async {
    if (_saving) return;
    final updated = commitment.copyWith(enabled: enabled);
    setState(() => _saving = true);
    try {
      await DatabaseService.instance.saveCommitment(updated);
      if (!mounted) return;
      setState(
        () => _commitments = [
          for (final c in _commitments) c.id == updated.id ? updated : c,
        ],
      );
    } catch (_) {
      _showError('Could not update the commitment. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _commitmentSubtitle(Commitment c) {
    final times =
        '${Commitment.hm(c.startMinutes)}–${Commitment.hm(c.endMinutes)}';
    if (!c.isRecurring) return '${c.date} · $times';
    // Same week order as the editor.
    final days = [
      for (final d in WeekStart.order(context))
        if (c.weekdays.contains(d)) Commitment.weekdayNames[d]!,
    ];
    return '${days.join(', ')} · $times';
  }





  Future<void> _pickWakeReminderTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _settings.wakeReminderHour,
        minute: _settings.wakeReminderMinute,
      ),
    );
    if (!mounted || picked == null) return;
    await _saveSettings(
      _settings.copyWith(
        wakeReminderHour: picked.hour,
        wakeReminderMinute: picked.minute,
      ),
    );
  }

  Future<void> _addCheckpointTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (!mounted || picked == null) return;
    final minute = picked.hour * 60 + picked.minute;
    final times = {..._settings.checkpointMinutesOfDay, minute}.toList()
      ..sort();
    await _saveSettings(_settings.copyWith(checkpointMinutesOfDay: times));
  }

  Future<void> _pickDayReset() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _settings.dayResetMinutes ~/ 60,
        minute: _settings.dayResetMinutes % 60,
      ),
    );
    if (picked == null || !mounted) return;
    _saveSettings(
      _settings.copyWith(dayResetMinutes: picked.hour * 60 + picked.minute),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      if (_loadError != null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_loadError!),
              TextButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    return AbsorbPointer(
      absorbing: _saving,
      child: ListView(
        children: [
          if (_saving) const LinearProgressIndicator(),
          const _SectionHeader('Appearance'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(
                  value: ThemeMode.system,
                  label: Text('System'),
                  icon: Icon(Icons.brightness_auto),
                ),
                ButtonSegment(
                  value: ThemeMode.light,
                  label: Text('Light'),
                  icon: Icon(Icons.light_mode),
                ),
                ButtonSegment(
                  value: ThemeMode.dark,
                  label: Text('Dark'),
                  icon: Icon(Icons.dark_mode),
                ),
              ],
              selected: {ThemeController.instance.mode.value},
              onSelectionChanged: (selection) => _setThemeMode(selection.first),
            ),
          ),
          const _SectionHeader('Day'),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Wake reminder'),
            trailing: _ValueWithInfo(
              value: TimeOfDay(
                hour: _settings.wakeReminderHour,
                minute: _settings.wakeReminderMinute,
              ).format(context),
              infoTitle: 'Wake reminder',
              info:
                  'Your target wake-up time. Waking up much earlier or later '
                  'than this sets the day mode (early, normal, late, emergency). '
                  'The reminder is scheduled for the next occurrence and renewed when you open '
                  'the app or change the time. Reopen the app after changing '
                  'time zones. Without exact-alarm access it may arrive late.',
            ),
            onTap: _pickWakeReminderTime,
          ),
          ListTile(
            leading: const Icon(Icons.event_repeat),
            title: const Text('New day starts at'),
            trailing: _ValueWithInfo(
              value: TimeOfDay(
                hour: _settings.dayResetMinutes ~/ 60,
                minute: _settings.dayResetMinutes % 60,
              ).format(context),
              infoTitle: 'New day starts at',
              info:
                  'Your routine resets at this time. If it is still '
                  'unfinished, it carries over until you finish it or distill.',
            ),
            onTap: _pickDayReset,
          ),
          ListTile(
            leading: const Icon(Icons.calendar_view_week_outlined),
            title: const Text('Week starts on'),
            trailing: DropdownButton<int>(
              value: _settings.weekStart,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 0, child: Text('System')),
                DropdownMenuItem(value: 6, child: Text('Saturday')),
                DropdownMenuItem(value: 7, child: Text('Sunday')),
                DropdownMenuItem(value: 1, child: Text('Monday')),
              ],
              onChanged: (value) {
                if (value != null && !_saving) {
                  _saveSettings(_settings.copyWith(weekStart: value));
                }
              },
            ),
          ),
          _SectionHeader(
            'Fixed commitments',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Weekly schedule',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ScheduleScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.calendar_view_week_outlined),
                ),
                IconButton(
                  tooltip: 'Add commitment',
                  onPressed: () => _editCommitment(null),
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
          Builder(
            builder: (context) {
              // Single-day events in the past are history, not settings.
              final today = dayKey(DateTime.now());
              final shown =
                  _commitments
                      .where((c) => c.isRecurring || c.date!.compareTo(today) >= 0)
                      .toList()
                    ..sort((a, b) => a.startMinutes.compareTo(b.startMinutes));
              if (shown.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'None yet.',
                  ),
                );
              }
              return Column(
                children: [
                  for (final c in shown)
                    ListTile(
                      key: ValueKey('commitment-${c.id}'),
                      leading: Icon(c.isRecurring ? Icons.repeat : Icons.event),
                      title: Text(c.title),
                      subtitle: Text(_commitmentSubtitle(c)),
                      onTap: () => _editCommitment(c),
                      trailing: Switch(
                        value: c.enabled,
                        onChanged: (value) => _toggleCommitment(c, value),
                      ),
                    ),
                ],
              );
            },
          ),
          const _SectionHeader('Breaks'),
          _SliderTile(
            icon: Icons.space_bar,
            title: 'Short break',
            valueText: _settings.bufferMinutes == 0
                ? 'Off'
                : '${_settings.bufferMinutes} min',
            info: 'Timer that runs after a finished block when more blocks of '
                'the same category follow.',
            value: _settings.bufferMinutes.toDouble(),
            min: 0,
            max: 30,
            divisions: 30,
            onChanged: (value) => setState(
              () => _settings = _settings.copyWith(bufferMinutes: value.round()),
            ),
            onChangeEnd: (value) =>
                _saveSettings(_settings.copyWith(bufferMinutes: value.round())),
          ),
          _SliderTile(
            icon: Icons.weekend_outlined,
            title: 'Long break',
            valueText: _settings.longBreakMinutes == 0
                ? 'Off'
                : '${_settings.longBreakMinutes} min',
            info: 'Timer that runs after the last block of a category.',
            value: _settings.longBreakMinutes.toDouble().clamp(0, 90),
            min: 0,
            max: 90,
            divisions: 18,
            onChanged: (value) => setState(
              () => _settings = _settings.copyWith(
                longBreakMinutes: value.round(),
              ),
            ),
            onChangeEnd: (value) => _saveSettings(
              _settings.copyWith(longBreakMinutes: value.round()),
            ),
          ),
          _SectionHeader(
            'Checkpoints',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _InfoButton(
                  title: 'Checkpoints',
                  text:
                      'At these times of day a reminder asks you to review your '
                      'progress in Today. They only occur between wake time and '
                      'the routine deadline, and stop once nothing is left to do.',
                ),
                IconButton(
                  tooltip: 'Add checkpoint time',
                  onPressed: _addCheckpointTime,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _settings.checkpointMinutesOfDay.isEmpty
                ? Text(
                    'No times set.',
                    style: Theme.of(context).textTheme.bodySmall,
                  )
                : Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final minute in _settings.checkpointMinutesOfDay)
                        InputChip(
                          key: ValueKey('remove-checkpoint-$minute'),
                          label: Text(
                            TimeOfDay(
                              hour: minute ~/ 60,
                              minute: minute % 60,
                            ).format(context),
                          ),
                          deleteButtonTooltipMessage: 'Remove checkpoint time',
                          onDeleted: () => _saveSettings(
                            _settings.copyWith(
                              checkpointMinutesOfDay: _settings
                                  .checkpointMinutesOfDay
                                  .where((value) => value != minute)
                                  .toList(),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          _SliderTile(
            icon: Icons.science_outlined,
            title: 'Distill keeps progress of',
            valueText: _settings.distillKeepValue == 0
                ? 'Any'
                : _settings.distillKeepMode == DistillKeepMode.minutes
                ? '${_settings.distillKeepValue} min'
                : '${_settings.distillKeepValue}%',
            info:
                'When you distill, unfinished blocks with at least this much '
                'timer progress are kept as partial sessions; the rest are '
                'discarded.',
            value: _settings.distillKeepValue.toDouble(),
            min: 0,
            max: _settings.distillKeepMode == DistillKeepMode.minutes
                ? 60
                : 100,
            divisions: _settings.distillKeepMode == DistillKeepMode.minutes
                ? 60
                : 20,
            onChanged: (value) => setState(
              () => _settings = _settings.copyWith(
                distillKeepValue: value.round(),
              ),
            ),
            onChangeEnd: (value) => _saveSettings(
              _settings.copyWith(distillKeepValue: value.round()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<DistillKeepMode>(
              segments: const [
                ButtonSegment(
                  value: DistillKeepMode.minutes,
                  label: Text('Minutes'),
                ),
                ButtonSegment(
                  value: DistillKeepMode.percent,
                  label: Text('Percent'),
                ),
              ],
              selected: {_settings.distillKeepMode},
              onSelectionChanged: (selection) => _saveSettings(
                _settings.copyWith(
                  distillKeepMode: selection.first,
                  // Ranges differ, so start from a sensible default.
                  distillKeepValue:
                      selection.first == DistillKeepMode.minutes ? 5 : 20,
                ),
              ),
            ),
          ),
          const _SectionHeader('Notes'),
          SwitchListTile(
            secondary: const Icon(Icons.task_alt),
            title: const Text('Keep ticks for the next day'),
            subtitle: Text(
              _settings.keepNoteTicksAcrossDays
                  ? 'Ticked notes stay ticked'
                  : 'Notes reset every new day',
            ),
            value: _settings.keepNoteTicksAcrossDays,
            onChanged: (value) => _saveSettings(
              _settings.copyWith(keepNoteTicksAcrossDays: value),
            ),
          ),
          const _SectionHeader('Notifications'),
          for (final event in AlertEvent.values)
            _AlertTile(
              key: ValueKey('alert-${event.name}'),
              event: event,
              style: _settings.alertFor(event),
              onChanged: (style) => _saveSettings(
                _settings.copyWith(
                  alerts: {..._settings.alerts, event: style},
                  // The old standalone break-end tone now lives on the alert.
                  clearBreakAlarm: event == AlertEvent.breakEnd,
                ),
              ),
            ),
          const BackupSection(),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Section title with an optional trailing action (e.g. an add button).
class _SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const _SectionHeader(this.title, {this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 8, 4),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// Explanations live behind this button instead of cluttering the list.
class _InfoButton extends StatelessWidget {
  final String title;
  final String text;

  const _InfoButton({required this.title, required this.text});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'About $title',
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.info_outline, size: 20),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ValueWithInfo extends StatelessWidget {
  final String value;
  final String infoTitle;
  final String info;

  const _ValueWithInfo({
    required this.value,
    required this.infoTitle,
    required this.info,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: Theme.of(context).textTheme.titleMedium),
        _InfoButton(title: infoTitle, text: info),
      ],
    );
  }
}

/// Title and current value on one line, slider below; optional info button.
class _SliderTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String valueText;
  final String? info;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _SliderTile({
    required this.icon,
    required this.title,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    required this.onChangeEnd,
    this.info,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(valueText, style: Theme.of(context).textTheme.titleMedium),
              if (info != null) _InfoButton(title: title, text: info!),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    );
  }
}


/// Alert style editor for one event: on/off, sound, vibration and whether the
/// sound repeats (alarm-like) until the notification is opened or dismissed.
class _AlertTile extends StatelessWidget {
  final AlertEvent event;
  final AlertStyle style;
  final ValueChanged<AlertStyle> onChanged;

  const _AlertTile({
    super.key,
    required this.event,
    required this.style,
    required this.onChanged,
  });

  static const _soundLabels = {
    AlertSound.standard: 'Default',
    AlertSound.alarm: 'Alarm',
    AlertSound.silent: 'Silent',
  };

  @override
  Widget build(BuildContext context) {
    final silent = style.sound == AlertSound.silent;
    return ExpansionTile(
      title: Text(event.label),
      subtitle: Text(
        !style.enabled
            ? 'Off'
            : '${_soundLabels[style.sound]}'
                  '${style.vibrate ? ' · vibrate' : ''}'
                  '${style.repeat && !silent ? ' · repeats' : ''}',
      ),
      trailing: Switch(
        value: style.enabled,
        onChanged: (value) => onChanged(style.copyWith(enabled: value)),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<AlertSound>(
            segments: [
              for (final sound in AlertSound.values)
                ButtonSegment(value: sound, label: Text(_soundLabels[sound]!)),
            ],
            selected: {style.sound},
            onSelectionChanged: (selection) =>
                onChanged(style.copyWith(sound: selection.first)),
          ),
        ),
        ListTile(
          enabled: !silent,
          title: const Text('Tone'),
          subtitle: Text(style.uriTitle ?? 'WakeFlow default'),
          trailing: style.uri == null
              ? null
              : IconButton(
                  tooltip: 'Use default',
                  icon: const Icon(Icons.restart_alt),
                  onPressed: () => onChanged(style.copyWith(clearUri: true)),
                ),
          onTap: silent
              ? null
              : () async {
                  final picked = await AlarmSound.pickAlarm(current: style.uri);
                  if (picked == null) return;
                  onChanged(
                    style.copyWith(uri: picked.uri, uriTitle: picked.title),
                  );
                },
        ),
        SwitchListTile(
          title: const Text('Vibrate'),
          value: style.vibrate,
          onChanged: (value) => onChanged(style.copyWith(vibrate: value)),
        ),
        SwitchListTile(
          title: const Text('Repeat (up to 3 min)'),
          value: style.repeat && !silent,
          onChanged: silent
              ? null
              : (value) => onChanged(style.copyWith(repeat: value)),
        ),
      ],
    );
  }
}
