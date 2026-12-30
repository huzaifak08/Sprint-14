import 'dart:async';
import 'dart:io';
import 'dart:developer' as dev;
import 'package:app_settings/app_settings.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/services/calls/call_pushes.dart';
import 'package:digital_munshi/services/chat_delivery.dart';
import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:digital_munshi/services/project_notifications.dart';
import 'package:digital_munshi/views/chat_views/chat_view.dart';
import 'package:digital_munshi/views/projects_views/project_detail_view.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as ts;
import 'package:flutter_timezone/flutter_timezone.dart';

/// Payload prefix of Savings Planner reminders ("savings:{entryId}").
const String reminderPayloadPrefix = 'savings:';

class NotificationCloudService {
  FirebaseMessaging get _firebaseMessaging => FirebaseMessaging.instance;
  FlutterLocalNotificationsPlugin get _flutterLocalNotiPlugin =>
      FlutterLocalNotificationsPlugin();

  // For schedule:
  static bool _timezoneInitialized = false;

  // Initialise the local-notifications plugin and attach FCM listeners only
  // once per app run. Previously every foreground message re-initialised the
  // plugin and added another onMessage listener, so listeners piled up.
  static bool _localPluginInitialized = false;
  static bool _foregroundListenerAttached = false;
  static bool _interactionListenerAttached = false;
  static RemoteMessage? _lastForegroundMessage;

  // Must match the channel used by FCM sends and AndroidManifest.xml.
  static const String _defaultChannelId = 'digital_munshi_general';
  static const String _defaultChannelName = 'Digital Munshi notifications';

  /// The app's notification channel, for other schedulers (reminders).
  static const String channelId = _defaultChannelId;
  static const String channelName = _defaultChannelName;

  /// Set by the Windows app: how it introduces itself to Windows, and what a
  /// click on a reminder does. (On a phone a click opens the app by itself.)
  static WindowsInitializationSettings? windows;
  static void Function()? onReminderClick;

  /// Set by the Windows app: runs before a reminder is scheduled.
  static Future<void> Function()? beforeReminder;

  /// Creates the default channel up front so pushes received while the app
  /// is in the background (FCM default channel) use it from the start.
  Future<void> createDefaultChannel() async {
    if (!Platform.isAndroid) return;
    await _flutterLocalNotiPlugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            _defaultChannelId,
            _defaultChannelName,
            description: 'Reminders, invites and activity updates',
            importance: Importance.high,
          ),
        );
  }

  //* Notification Permission:
  Future<void> requestNotificationPermission() async {
    NotificationSettings settings = await _firebaseMessaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );

    if (settings.authorizationStatus == AuthorizationStatus.authorized) {
      dev.log("NOTIFICATIONS PERMISSIONS GRANTED");
    } else if (settings.authorizationStatus ==
        AuthorizationStatus.provisional) {
      dev.log("NOTIFICATIONS PERMISSIONS PROVISIONAL");
    } else {
      dev.log("NOTIFICATIONS PERMISSIONS DENIED (ELSE)");

      await AppSettings.openAppSettings(type: AppSettingsType.notification);
    }
  }

  //* Get Device Token:
  Future<String?> getDeviceToken() async {
    if (!isPhoneApp) return null; // only phones get push notifications
    return _firebaseMessaging.getToken();
  }

  //* Notifications Listener (local plugin setup, runs once):
  Future<void> firebaseNotificationsInit(
    BuildContext context,
    RemoteMessage message,
  ) async {
    _lastForegroundMessage = message;
    await ensureLocalNotificationsReady();
  }

  /// Sets up the local-notifications plugin (once per app run). Needed
  /// before showing or scheduling anything, e.g. Savings Planner reminders
  /// scheduled at start-up before any push has arrived.
  Future<void> ensureLocalNotificationsReady() async {
    if (_localPluginInitialized) return;
    _localPluginInitialized = true;

    final initSetting = InitializationSettings(
      android: const AndroidInitializationSettings(
        "@drawable/ic_stat_notification",
      ),
      iOS: const DarwinInitializationSettings(),
      windows: windows,
    );

    // For Schedule Notifications only:
    await initializeTimeZone();

    await _flutterLocalNotiPlugin.initialize(
      settings: initSetting,
      // Reply / Mark as read on a chat notification with the app closed.
      onDidReceiveBackgroundNotificationResponse: chatNotificationBackground,
      onDidReceiveNotificationResponse: (response) async {
        // Planner reminders just open the app; they aren't push messages.
        if (response.payload?.startsWith(reminderPayloadPrefix) ?? false) {
          onReminderClick?.call();
          return;
        }
        // A project reminder: its button, or a tap that opens the project.
        final project = ProjectNotifications.projectOf(response.payload);
        if (project != null) {
          if (await ProjectNotifications.handleAction(response)) return;
          await _openProject(project);
          return;
        }
        // A chat notification: its buttons, or a tap that opens the chat.
        final chat = ChatNotifications.targetOf(response.payload);
        if (chat != null) {
          if (await ChatNotifications.handleAction(response)) return;
          _openChat(chat.chatId, chat.messageId);
          return;
        }
        final tapped = _lastForegroundMessage;
        if (tapped != null) {
          handleMessage(AppData.shared.navigatorKey.currentContext, tapped);
        }
      },
    );
  }

  // For Schedule notifications only:
  Future<void> initializeTimeZone() async {
    if (_timezoneInitialized) return;

    ts.initializeTimeZones();
    final TimezoneInfo info = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(info.identifier));

    _timezoneInitialized = true;
  }

  //* Foreground Notifications:
  Future<void> handleForegroundNotifications(BuildContext context) async {
    if (_foregroundListenerAttached) return;
    _foregroundListenerAttached = true;

    FirebaseMessaging.onMessage.listen((message) async {
      RemoteNotification? notification = message.notification;
      // AndroidNotification? androidNoti = message.notification?.android;

      if (kDebugMode) {
        dev.log("NOTIFICATION TITLE: ${notification?.title}");
        dev.log("NOTIFICATION BODY: ${notification?.body}");
      }

      // ios:
      if (Platform.isIOS) {
        iosForegroundMessage();
      }

      // Calls ring inside the app while it's in front.
      if (await CallPushes.handle(message.data, inFront: true)) return;

      // A silent push (muted chat): nothing to show, only to mark.
      if (message.data['type'] == ChatPushType.delivery) {
        unawaited(markChatDelivered(message.data));
        return;
      }

      // A message for the chat already on screen: it shows there (and is
      // marked read).
      if (message.data['type'] == ChatPushType.message &&
          message.data['chatId'] == ChatPresence.openChatId) {
        return;
      }
      // Two grey ticks for the sender now, not once the chat is fetched.
      unawaited(markChatDelivered(message.data));

      // Android: chat pushes carry only data; the app draws them (with
      // Reply and Mark as read).
      if (message.data['type'] == ChatPushType.message && Platform.isAndroid) {
        await ChatNotifications.showMessage(message.data);
        return;
      }

      // Project reminders: the app draws them (the day-14 one has a
      // button).
      if (await ProjectNotifications.showPush(message.data)) return;

      // android:
      if (Platform.isAndroid) {
        await firebaseNotificationsInit(
          AppData.shared.navigatorKey.currentContext ?? context,
          message,
        );
        await showNotification(message);
      }
    });
  }

  //* Render Notification:
  Future<void> showNotification(RemoteMessage message) async {
    if (message.notification != null) {
      // Channel Setting (the android block / channel id can be missing):
      final channelId =
          message.notification?.android?.channelId ?? _defaultChannelId;
      AndroidNotificationChannel channel = AndroidNotificationChannel(
        channelId,
        channelId == _defaultChannelId ? _defaultChannelName : channelId,
        importance: Importance.high,
        showBadge: true,
        playSound: true,
      );

      // Android Setting:
      AndroidNotificationDetails
      androidNotificationDetails = AndroidNotificationDetails(
        channel.id,
        channel.name,
        channelDescription: "channelDescription",
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        sound: channel.sound,
        // actions: [
        //   AndroidNotificationAction(
        //     "reply_id",
        //     "Reply",
        //     showsUserInterface: true,
        //     inputs: [
        //       AndroidNotificationActionInput(label: "Type your message..."),
        //     ],
        //   ),

        //   AndroidNotificationAction(
        //     "mark_as_done_id",
        //     "Mark as done",
        //     showsUserInterface: true,
        //   ),
        // ],
      );

      // IOS Setting:
      DarwinNotificationDetails darwinNotificationDetails =
          const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          );

      // Merge Settings:
      NotificationDetails notificationDetails = NotificationDetails(
        android: androidNotificationDetails,
        iOS: darwinNotificationDetails,
      );

      final int safeUniqueNotificationId = DateTime.now().millisecondsSinceEpoch
          .remainder(100000);

      // Show Notifications:
      await _flutterLocalNotiPlugin.show(
        id: safeUniqueNotificationId,
        title: message.notification?.title,
        body: message.notification?.body,
        notificationDetails: notificationDetails,
        payload: "Send anything as payload as per need",
      );
    }
  }

  Future<void> iosForegroundMessage() async {
    await _firebaseMessaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );
  }

  //* Background and Terminated Notifications:
  Future<void> setUpInteractMessage(BuildContext context) async {
    if (_interactionListenerAttached) return;
    _interactionListenerAttached = true;

    // Background State:
    // onMessageOpenedApp --> Tappable notification to navigate
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      handleMessage(
        AppData.shared.navigatorKey.currentContext ?? context,
        message,
      );
    });

    // Opened from a notification the app drew (Android), app closed.
    unawaited(_openFromLaunch());

    // Terminated State:
    _firebaseMessaging.getInitialMessage().then((RemoteMessage? message) {
      if (message != null && message.data.isNotEmpty) {
        handleMessage(
          AppData.shared.navigatorKey.currentContext ?? context,
          message,
        );
      }
    });
  }

  Future<void> handleMessage(
    BuildContext? context, // Optional - we won't use it for navigation
    RemoteMessage message,
  ) async {
    if (message.data['type'] == ChatPushType.message) {
      _openChat(
        message.data['chatId'] as String?,
        _chatMessageId(message.data),
      );
      return;
    }
    // A project reminder on iPhone (Android's are drawn by the app).
    if ('${message.data['type']}'.startsWith(ProjectNotifications.typePrefix)) {
      await _openProject('${message.data['projectId'] ?? ''}');
      return;
    }
    // if (message.data['view'] == "chat") {
    // Extract data with null checks
    //   final userDataString = message.data['user'] as String?;
    //   final roomId = message.data['roomId'];

    //   if (userDataString == null || roomId == null) {
    //     debugPrint('Missing user or roomId in FCM payload');
    //     return;
    //   }

    //   try {
    //     UserModel user = UserModel.fromJson(userDataString);

    //     // Safe navigation using GLOBAL key (no local context needed)
    //     final navigator = AppData.shared.navigatorKey.currentState;
    //     if (navigator == null || !navigator.mounted) {
    //       debugPrint(
    //         'Navigator not available or unmounted - skipping navigation',
    //       );
    //       return;
    //     }

    //     // Push the route
    //     navigator.push(
    //       MaterialPageRoute(
    //         builder: (context) => ChatMessagesView(roomId: roomId, user: user),
    //       ),
    //     );

    //     debugPrint('Navigation pushed successfully');
    //   } catch (e, stackTrace) {
    //     debugPrint('Error in handleMessage: $e');
    //     debugPrint('Stack trace: $stackTrace');
    //     if (context != null && context.mounted) {
    //       ScaffoldMessenger.of(
    //         context,
    //       ).showSnackBar(SnackBar(content: Text('Navigation error: $e')));
    //     }
    //   }
    // } else if (message.data['view'] == "product") {
    //   try {
    //     // Safe navigation using GLOBAL key (no local context needed)
    //     final navigator = AppData.shared.navigatorKey.currentState;
    //     if (navigator == null || !navigator.mounted) {
    //       debugPrint(
    //         'Navigator not available or unmounted - skipping navigation',
    //       );
    //       return;
    //     }

    //     AppProviderContainer.instance.invalidate(commentsNotifierProvider);

    //     // Push the route
    //     navigator.push(
    //       MaterialPageRoute(
    //         builder: (context) =>
    //             ProductDetailView(productId: message.data['productId']),
    //       ),
    //     );

    //     debugPrint('Navigation pushed successfully');
    //   } catch (e, stackTrace) {
    //     debugPrint('Error in handleMessage: $e');
    //     debugPrint('Stack trace: $stackTrace');
    //     if (context != null && context.mounted) {
    //       ScaffoldMessenger.of(
    //         context,
    //       ).showSnackBar(SnackBar(content: Text('Navigation error: $e')));
    //     }
    //   }
    // }
  }

  /// The app was started by tapping a chat notification or a project
  /// reminder: opens that chat or project.
  Future<void> _openFromLaunch() async {
    try {
      await ensureLocalNotificationsReady();
      final launch = await _flutterLocalNotiPlugin
          .getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp != true) return;
      final response = launch!.notificationResponse;
      final project = ProjectNotifications.projectOf(response?.payload);
      if (project != null) {
        if (response?.actionId == null) await _openProject(project);
        return;
      }
      final chat = ChatNotifications.targetOf(response?.payload);
      // A tap, or a missed call's "Message" (other buttons don't open it).
      final action = response?.actionId;
      if (chat == null ||
          (action != null && action != ChatNotifications.actionCallMessage)) {
        return;
      }
      _openChat(chat.chatId, chat.messageId);
    } catch (e) {
      dev.log('Launch notification not read: $e', name: 'Notifications');
    }
  }

  /// The message a chat push is about. Older pushes carry it only in their
  /// id: "chat_{uidA}_{uidB}_{messageId}" (message ids have no '_').
  static String? _chatMessageId(Map<String, dynamic> data) {
    final id = data['messageId'];
    if (id is String && id.isNotEmpty) return id;
    final n = data['notificationId'];
    if (n is String && n.startsWith('chat_')) return n.split('_').last;
    return null;
  }

  /// Opens the project a reminder is about, for the app's owner.
  Future<void> _openProject(String projectId) async {
    try {
      final providers = AppProviderContainer.instance;
      final projects = await providers.read(projectProvider.future);
      final project = projects.where((p) => p.id == projectId).firstOrNull;
      if (project == null || !providers.read(isAppOwnerProvider)) return;
      AppData.shared.navigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => ProjectDetailView(project: project)),
      );
    } catch (e) {
      dev.log('Project not opened: $e', name: 'Notifications');
    }
  }

  /// Opens the chat a push was about (chat ids are "uidA_uidB") at the
  /// message, highlighted.
  void _openChat(String? chatId, String? messageId) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final navigator = AppData.shared.navigatorKey.currentState;
    if (chatId == null || me == null || navigator == null) return;
    if (ChatPresence.routeChatId == chatId) {
      if (messageId != null) {
        ChatPresence.focusRequest.value = (
          chatId: chatId,
          messageId: messageId,
        );
      }
      return;
    }
    final ids = chatId.split('_');
    if (ids.length != 2 || !ids.contains(me)) return;
    final other = ids.first == me ? ids.last : ids.first;
    navigator.push(
      MaterialPageRoute(
        builder: (_) =>
            ChatView(chatId: chatId, otherId: other, focusMessageId: messageId),
      ),
    );
  }

  //* Schedule a notification: hours(0-23) mins(0-59):
  Future<void> scheduleNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledDateTime,
    String? payload,
  }) async {
    String formattedPayload = DateFormat(
      'dd MMM yyyy, hh:mm a',
    ).format(scheduledDateTime);

    if (Platform.isAndroid) {
      final androidImplementation = _flutterLocalNotiPlugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();

      bool? canSchedule = await androidImplementation
          ?.canScheduleExactNotifications();

      if (canSchedule == false) {
        dev.log("Permission denied for exact alarms.");
        await androidImplementation?.requestExactAlarmsPermission();
        return;
      }
    }

    await initializeTimeZone();
    final location = tz.local;

    // Convert DateTime to TZDateTime
    var scheduledDate = tz.TZDateTime.from(scheduledDateTime, location);

    // Safety Check: If the time is in the past, don't schedule (or schedule 10s from now for testing)
    if (scheduledDate.isBefore(tz.TZDateTime.now(location))) {
      dev.log("Scheduled date $scheduledDate is in the past. Skipping.");
      return;
    }

    dev.log("Notification ID: $id | Date: $scheduledDate | Title: $title");

    await _flutterLocalNotiPlugin.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      payload: formattedPayload,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          _defaultChannelId,
          _defaultChannelName,
          channelDescription: 'Notifications for app testing milestones',
          importance: Importance.max,
          priority: Priority.high,
          icon: '@drawable/ic_stat_notification',
          color: Color(0xFF4285F4),
        ),
        iOS: DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
    );

    dev.log("Notification $id scheduled successfully.");
  }

  Future<List<PendingNotificationRequest>> checkPendingNotifications() async {
    final List<PendingNotificationRequest> pendingRequests =
        await _flutterLocalNotiPlugin.pendingNotificationRequests();

    dev.log("PENDING NOTIFICATIONS COUNT: ${pendingRequests.length}");
    // for (var request in pendingRequests) {
    //   dev.log("Pending ID: ${request.id} - ${request.title}");
    // }

    return pendingRequests;
  }

  Future<void> cancelAllNotifications() async {
    await _flutterLocalNotiPlugin.cancelAll();
  }

  Future<void> cancelProjectNotifications({required int id}) async {
    await _flutterLocalNotiPlugin.cancel(id: id);
  }

  Future<void> subscribeToAll() async {
    await _firebaseMessaging.subscribeToTopic("all");
    dev.log("Subscribed to ALL", name: "Notifications Cloud Service");
  }
}
