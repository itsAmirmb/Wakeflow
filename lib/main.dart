import 'dart:async';

import 'package:flutter/material.dart';

import 'models/app_settings.dart';
import 'screens/home_screen.dart';
import 'services/notification_service.dart';
import 'services/database_service.dart';
import 'services/theme_controller.dart';
import 'services/week_start.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  // Required before any plugin (sqflite, notifications) is used prior to runApp.
  WidgetsFlutterBinding.ensureInitialized();

  runApp(const WakeFlowApp());
  // Render before plugins/permissions. All asynchronous bootstrap errors are
  // handled below; a denied permission never prevents runApp.
  unawaited(_loadSettingsAndApply());
}

Future<void> _loadSettingsAndApply() async {
  var settings = const AppSettings();
  try {
    settings = await DatabaseService.instance.getSettings();
  } on Object catch (error) {
    debugPrint('Settings load failed, using defaults: $error');
  }

  ThemeController.instance.setFromStored(settings.themeMode);
  WeekStart.setting.value = settings.weekStart;
  try {
    await NotificationService.instance.requestPermissions();
  } catch (error) {
    debugPrint('Notification permission request failed: $error');
  }
  try {
    await NotificationService.instance.scheduleWakeReminder(
      hour: settings.wakeReminderHour,
      minute: settings.wakeReminderMinute,
    );
  } catch (error) {
    debugPrint('Wake reminder scheduling failed (app continues): $error');
  }
}

class WakeFlowApp extends StatelessWidget {
  const WakeFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.mode,
      builder: (context, themeMode, _) {
        return MaterialApp(
          title: 'WakeFlow',
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: themeMode,
          home: const HomeScreen(),
        );
      },
    );
  }
}
