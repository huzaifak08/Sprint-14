import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';
import 'package:digital_munshi_windows/start/store_copy.dart';

/// Savings reminders as Windows notifications, through the phone's own
/// [SavingsReminderService]. Windows keeps them, so they also appear while the
/// app is closed.
abstract final class WindowsReminders {
  /// The installer has the same two, to open the app on a click and to clean
  /// up after it. The Store's copy has a click id of its own, in
  /// store/AppxManifest.xml, so a click opens the copy that reminded.
  static const _appId = 'DigitalMunshi.Windows';
  static final _clickId = isStoreCopy
      ? '3f1b8a62-94de-4c0f-8a77-5e20b9d6c413'
      : '7d0c2f5e-3b7a-4c55-9a53-3d1f0c6e8b21';

  static void start(ProviderContainer container) {
    NotificationCloudService.windows = WindowsInitializationSettings(
      appName: appName,
      appUserModelId: _appId,
      guid: _clickId,
      iconPath: p
          .join(
            p.dirname(Platform.resolvedExecutable),
            'data/flutter_assets/assets/notification.png',
          )
          .replaceAll('/', r'\'),
    );
    // Opening the app again shows the open window (one_window.cpp).
    NotificationCloudService.bringToFront = () =>
        Process.start(Platform.resolvedExecutable, const []).ignore();

    NotificationCloudService.beforeReminder = _introduce;

    SavingsReminderService.instance.rescheduleAll();
    // Loading the events also brings what was planned on the phone, and
    // schedules it.
    container.listen(eventLedgerProvider, (_, _) {});
  }

  static const _introducedKey = 'windows_reminders_introduced';

  /// Windows silently drops scheduled notifications of an app that never
  /// showed one. So the first reminder planned on this PC starts with a word
  /// that reminders come here.
  static Future<void> _introduce() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_introducedKey) ?? false) return;
    await FlutterLocalNotificationsPlugin().show(
      id: 1,
      title: 'Reminders are on',
      body: 'Planned payments will be announced here.',
      payload: reminderPayloadPrefix,
    );
    await prefs.setBool(_introducedKey, true);
  }
}
