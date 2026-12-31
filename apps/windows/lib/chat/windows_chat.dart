import 'dart:async';
import 'dart:developer' as dev;

import 'package:flutter/widgets.dart';
import 'package:flutter_image_compress_platform_interface/flutter_image_compress_platform_interface.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:digital_munshi/services/presence_service.dart';
import 'package:digital_munshi_windows/chat/windows_image_compress.dart';

/// Makes the phone's chat work on Windows: keeps it up to date from every
/// page, announces new messages (a phone gets those from a push, which Windows
/// doesn't have, so only while the app is open), and shows when someone is
/// at the PC.
abstract final class WindowsChat {
  static StreamSubscription<List<ChatArrival>>? _arrivals;

  /// Lives as long as the app.
  static AppLifecycleListener? _window;

  static void start(ProviderContainer container) {
    FlutterImageCompressPlatform.instance = WindowsImageCompress();

    container.listen(chatSyncProvider, (_, _) {}, fireImmediately: true);
    container.listen(chatStoreProvider, (_, store) {
      _arrivals?.cancel();
      _arrivals = store?.arrivals.listen(
        (messages) => _announce(container, store.uid, messages),
      );
    }, fireImmediately: true);

    void presence() {
      final here =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      here && container.read(myUidProvider).isNotEmpty
          ? PresenceService.instance.goOnline()
          : PresenceService.instance.goOffline();
    }

    _window ??= AppLifecycleListener(onStateChange: (_) => presence());
    container.listen(myUidProvider, (_, _) => presence());
  }

  static Future<void> _announce(
    ProviderContainer container,
    String me,
    List<ChatArrival> arrivals,
  ) async {
    final chats = container.read(chatsProvider).value ?? const [];
    final news = worthAnnouncing(
      arrivals,
      me: me,
      now: DateTime.now(),
      quiet: {
        for (final c in chats)
          if (c.isMutedFor(me)) c.id,
        ?ChatPresence.openChatId, // on screen, with the window in front
      },
    );
    debugPrint(
      'OK DIAG arrived ${arrivals.map((a) => '${a.message.text}@${a.message.time}')} '
      'open=${ChatPresence.openChatId} news=${news.length}',
    );
    for (final (:chatId, :message) in news) {
      try {
        final sender = await container.read(
          userProvider(message.senderId).future,
        );
        await NotificationCloudService().ensureLocalNotificationsReady();
        final name = sender?.name ?? '';
        await FlutterLocalNotificationsPlugin().show(
          id: ChatNotifications.idFor(chatId),
          title: name.isEmpty ? 'New message' : name,
          body: message.snippet,
          payload: ChatNotifications.payloadFor(chatId, message.id),
        );
      } catch (e) {
        debugPrint('OK DIAG not announced: $e');
        dev.log('Message not announced: $e', name: 'WindowsChat');
      }
    }
  }

  /// The newest message of each chat that has news: from the other person,
  /// and just sent. What came in while the app was closed is only counted in
  /// the menu.
  @visibleForTesting
  static List<ChatArrival> worthAnnouncing(
    List<ChatArrival> arrivals, {
    required String me,
    required DateTime now,
    required Set<String> quiet,
  }) {
    final newest = <String, ChatArrival>{};
    for (final a in arrivals) {
      final m = a.message;
      if (quiet.contains(a.chatId) ||
          m.isMine(me) ||
          m.isSystem ||
          m.isDeleted ||
          (m.isCall && !(m.call?.missedForCallee ?? false)) ||
          now.difference(m.time) > const Duration(minutes: 10)) {
        continue;
      }
      final other = newest[a.chatId]?.message;
      if (other == null || m.time.isAfter(other.time)) newest[a.chatId] = a;
    }
    return newest.values.toList();
  }
}
