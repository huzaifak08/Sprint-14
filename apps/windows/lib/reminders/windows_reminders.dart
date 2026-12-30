import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';

/// Savings reminders as Windows notifications, through the phone's own
/// [SavingsReminderService]. Windows keeps them, so they also appear while the
/// app is closed.
abstract final class WindowsReminders {
  /// The installer has the same two, to open the app on a click and to clean
  /// up after it.
  static const _appId = 'DigitalMunshi.Windows';
  static const _clickId = '7d0c2f5e-3b7a-4c55-9a53-3d1f0c6e8b21';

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
    NotificationCloudService.onReminderClick = () =>
        Process.start(Platform.resolvedExecutable, const []).ignore();

    SavingsReminderService.instance.rescheduleAll();
    // Loading the events also brings what was planned on the phone, and
    // schedules it.
    container.listen(eventLedgerProvider, (_, _) {});
  }
}
