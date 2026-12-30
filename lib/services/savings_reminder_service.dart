import 'dart:developer' as dev;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/cache/tables/event_ledger_table.dart';
import 'package:digital_munshi/cache/tables/savings_entry_table.dart';
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';

/// Schedules Savings Planner reminders as notifications on this device.
///
/// Reminders live only on the device, so they are rebuilt from the saved
/// entries whenever the app starts and after each sync: a reinstall, a new
/// phone or a change made on another device all end up scheduled. Each
/// entry has one fixed notification id, so scheduling again just replaces it.
class SavingsReminderService {
  SavingsReminderService._();
  static final instance = SavingsReminderService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  final _notifications = NotificationCloudService();
  static final _money = NumberFormat('#,##0.##');

  /// On phones and in the Windows app; a browser can't.
  static bool get _shown =>
      isPhoneApp || NotificationCloudService.windows != null;

  /// Windows doesn't tell the payload, but has no other kind of scheduled
  /// notification either.
  static bool _isReminder(PendingNotificationRequest p) =>
      !isPhoneApp || (p.payload?.startsWith(reminderPayloadPrefix) ?? false);

  /// Fixed notification id for an entry (31-bit FNV-1a hash of its id).
  static int notificationId(String entryId) {
    var hash = 0x811c9dc5;
    for (final unit in entryId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash & 0x7fffffff;
  }

  /// "Coming up: Claude subscription" / "5,000 due in 2 days (Fri, 12 Jan)".
  static ({String title, String body}) reminderText(
    SavingsEntryModel entry,
    String eventTitle,
  ) {
    final due = entry.dueDate!;
    final days = entry.reminderDaysBefore ?? 0;
    final when = days == 1 ? 'tomorrow' : 'in $days days';
    final date = DateFormat('EEE, d MMM').format(due);
    return (
      title: 'Coming up: ${entry.title}',
      body:
          '${_money.format(entry.amount)} due $when ($date)'
          '${eventTitle.isEmpty ? '' : ' · $eventTitle'}',
    );
  }

  /// Schedules (or replaces) the reminder for [entry], or cancels it when
  /// the entry is done, deleted, has no reminder or its time has passed.
  Future<void> schedule(
    SavingsEntryModel entry, {
    String eventTitle = '',
  }) async {
    if (!_shown) return;
    try {
      await _notifications.ensureLocalNotificationsReady();
      final id = notificationId(entry.id);
      await _plugin.cancel(id: id);

      final at = entry.reminderAt;
      if (entry.isDone || entry.isDeleted || at == null) return;
      if (!at.isAfter(DateTime.now())) return;

      await NotificationCloudService.beforeReminder?.call();
      final text = reminderText(entry, eventTitle);
      await _plugin.zonedSchedule(
        id: id,
        title: text.title,
        body: text.body,
        scheduledDate: tz.TZDateTime.from(at, tz.local),
        payload: '$reminderPayloadPrefix${entry.id}',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            NotificationCloudService.channelId,
            NotificationCloudService.channelName,
            channelDescription: 'Reminders, invites and activity updates',
            importance: Importance.high,
            priority: Priority.high,
            icon: '@drawable/ic_stat_notification',
            color: Color(0xFF4285F4),
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: await _scheduleMode(),
      );
    } catch (e) {
      dev.log('Reminder scheduling failed: $e', name: 'SavingsReminders');
    }
  }

  Future<void> cancel(String entryId) async {
    if (!_shown) return;
    try {
      await _notifications.ensureLocalNotificationsReady();
      await _plugin.cancel(id: notificationId(entryId));
    } catch (e) {
      dev.log('Reminder cancel failed: $e', name: 'SavingsReminders');
    }
  }

  /// Rebuilds every planner reminder from the saved entries: schedules the
  /// ones that should exist and cancels any left over.
  Future<void> rescheduleAll() async {
    if (!_shown) return;
    try {
      await _notifications.ensureLocalNotificationsReady();
      final titles = {
        for (final l in await EventLedgerTable.getActiveLedgers())
          if (l.isSavings) l.id: l.title,
      };
      final wanted = [
        for (final e in await SavingsEntryTable.getWithReminders())
          if (titles.containsKey(e.eventId)) e,
      ];
      final wantedIds = {for (final e in wanted) notificationId(e.id)};

      for (final p in await _plugin.pendingNotificationRequests()) {
        if (_isReminder(p) && !wantedIds.contains(p.id)) {
          await _plugin.cancel(id: p.id);
        }
      }
      for (final e in wanted) {
        await schedule(e, eventTitle: titles[e.eventId] ?? '');
      }
    } catch (e) {
      dev.log('Reminder rebuild failed: $e', name: 'SavingsReminders');
    }
  }

  /// Removes every planner reminder (on sign-out).
  Future<void> cancelAll() async {
    if (!_shown) return;
    try {
      await _notifications.ensureLocalNotificationsReady();
      for (final p in await _plugin.pendingNotificationRequests()) {
        if (_isReminder(p)) await _plugin.cancel(id: p.id);
      }
    } catch (e) {
      dev.log('Reminder cleanup failed: $e', name: 'SavingsReminders');
    }
  }

  /// Exact when the phone allows it, otherwise within a few minutes.
  Future<AndroidScheduleMode> _scheduleMode() async {
    if (!Platform.isAndroid) return AndroidScheduleMode.exactAllowWhileIdle;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final exact = await android?.canScheduleExactNotifications() ?? false;
    return exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }
}
