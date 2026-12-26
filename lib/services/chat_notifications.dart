import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/project_notifications.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// One line of a chat's notification: a message, or my reply.
typedef ChatNotificationLine = ({String id, String text, int at, bool mine});

/// What a chat notification's tap or button is about.
typedef ChatNotificationTarget = ({String chatId, String? messageId});

/// A chat button was pressed: runs on its own (a separate isolate). Handed
/// to the app if it's running; otherwise it sets up Firebase itself.
@pragma('vm:entry-point')
Future<void> chatNotificationBackground(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  // The app is running: it does it (Firebase isn't started here then).
  if (await ChatNotifications.actionToApp(response)) return;
  DartPluginRegistrant.ensureInitialized();
  await Firebase.initializeApp();
  await ChatNotifications.handleAction(response);
}

/// Chat messages in the notification shade, WhatsApp style, and the chat
/// backup's progress bar.
///
/// On Android the app draws chat notifications itself (the push carries
/// only data), one per chat with its recent messages, and the Reply and
/// Mark as read buttons work without opening the app. On iPhone the system
/// shows the push as it comes.
abstract final class ChatNotifications {
  static final _plugin = FlutterLocalNotificationsPlugin();

  static const chatChannel = 'chat_messages';
  static const _chatChannelName = 'Chat messages';
  static const backupChannel = 'chat_backup';
  static const _backupChannelName = 'Chat backup';

  static const missedCallChannel = 'missed_calls';
  static const _missedCallChannelName = 'Missed calls';

  /// "Message" on a missed-call notification: opens the chat.
  static const actionCallMessage = 'call_message';

  static const actionReply = 'chat_reply';
  static const actionRead = 'chat_read';

  /// Lines kept in a chat's notification.
  static const maxLines = 8;

  static const _payloadPrefix = 'chat:';
  static const _icon = '@drawable/ic_stat_notification';

  /// The backup's progress notification.
  static const backupId = 2147480001;

  static String _linesKey(String chatId) => 'chat_notification.$chatId';

  // ------------------------------------------------------------ pure parts

  /// A chat's notification id, the same in every isolate and run (kept
  /// apart from the app's small ids).
  static int idFor(String chatId) {
    var h = 0x811c9dc5;
    for (final c in chatId.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return 0x40000000 | (h & 0x1fffffff);
  }

  static String payloadFor(String chatId, String? messageId) =>
      '$_payloadPrefix$chatId|${messageId ?? ''}';

  /// The chat (and message) a chat notification's [payload] names, or null
  /// for other notifications.
  static ChatNotificationTarget? targetOf(String? payload) {
    if (payload == null || !payload.startsWith(_payloadPrefix)) return null;
    final rest = payload.substring(_payloadPrefix.length).split('|');
    if (rest.first.isEmpty) return null;
    final messageId = rest.length > 1 && rest[1].isNotEmpty ? rest[1] : null;
    return (chatId: rest.first, messageId: messageId);
  }

  /// [lines] with [line] added: once (a push can come twice), in time
  /// order, the newest [maxLines].
  static List<ChatNotificationLine> withLine(
    List<ChatNotificationLine> lines,
    ChatNotificationLine line,
  ) {
    if (lines.any((l) => l.id == line.id)) return lines;
    final out = [...lines, line]..sort((a, b) => a.at.compareTo(b.at));
    return out.length > maxLines ? out.sublist(out.length - maxLines) : out;
  }

  // ------------------------------------------------------------ chat messages

  static Future<void> _ready() =>
      NotificationCloudService().ensureLocalNotificationsReady();

  static Future<List<ChatNotificationLine>> _lines(String chatId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // another isolate may have written
    final raw = prefs.getString(_linesKey(chatId));
    if (raw == null) return const [];
    try {
      return [
        for (final l in jsonDecode(raw) as List)
          (
            id: l['id'] as String,
            text: l['text'] as String,
            at: (l['at'] as num).toInt(),
            mine: l['mine'] == true,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> _saveLines(
    String chatId,
    List<ChatNotificationLine> lines,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _linesKey(chatId),
      jsonEncode([
        for (final l in lines)
          {'id': l.id, 'text': l.text, 'at': l.at, 'mine': l.mine},
      ]),
    );
  }

  /// Shows (or adds to) the notification of the chat a push is about
  /// (Android). Its [data] carries the chat, message, sender's name as
  /// title and the line as body. Does nothing for other pushes, or one
  /// already shown.
  static Future<void> showMessage(Map<String, dynamic> data) async {
    if (!Platform.isAndroid) return;
    final chatId = data['chatId'];
    final messageId = data['messageId'];
    final title = '${data['title'] ?? ''}';
    final body = '${data['body'] ?? ''}';
    if (chatId is! String || chatId.isEmpty) return;
    if (messageId is! String || messageId.isEmpty || body.isEmpty) return;
    try {
      final at =
          int.tryParse('${data['createdAt'] ?? ''}') ??
          DateTime.now().millisecondsSinceEpoch;
      final before = await _lines(chatId);
      final lines = withLine(before, (
        id: messageId,
        text: body,
        at: at,
        mine: false,
      ));
      if (identical(lines, before)) return; // shown already
      await _saveLines(chatId, lines);
      await _ready();
      await _show(chatId, messageId, title, lines);
    } catch (e) {
      dev.log('Chat notification not shown: $e', name: 'ChatNotifications');
    }
  }

  static Future<void> _show(
    String chatId,
    String? messageId,
    String title,
    List<ChatNotificationLine> lines, {
    bool silent = false,
  }) async {
    const me = Person(name: 'You', key: 'me');
    final sender = Person(name: title.isEmpty ? 'Chat' : title, key: chatId);
    await _plugin.show(
      id: idFor(chatId),
      title: title,
      body: lines.isEmpty ? '' : lines.last.text,
      payload: payloadFor(chatId, messageId),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          chatChannel,
          _chatChannelName,
          channelDescription: 'Messages from your chats',
          icon: _icon,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          silent: silent,
          onlyAlertOnce: silent,
          styleInformation: MessagingStyleInformation(
            me,
            groupConversation: false,
            messages: [
              for (final l in lines)
                Message(
                  l.text,
                  DateTime.fromMillisecondsSinceEpoch(l.at),
                  l.mine ? null : sender,
                ),
            ],
          ),
          actions: const [
            AndroidNotificationAction(
              actionReply,
              'Reply',
              semanticAction: SemanticAction.reply,
              inputs: [AndroidNotificationActionInput(label: 'Reply')],
            ),
            AndroidNotificationAction(
              actionRead,
              'Mark as read',
              semanticAction: SemanticAction.markAsRead,
            ),
          ],
        ),
      ),
    );
  }

  /// A missed call (Android): "Sara · Missed voice call", with a Message
  /// button; it and a tap open the chat. One per call, so a retried push
  /// shows it once. [data]: the call.missed push.
  static Future<void> showMissedCall(Map<String, dynamic> data) async {
    if (!Platform.isAndroid) return;
    final chatId = data['chatId'];
    final callId = data['callId'];
    if (chatId is! String || chatId.isEmpty || callId is! String) return;
    final name = '${data['callerName'] ?? ''}';
    final at = int.tryParse('${data['at'] ?? ''}');
    try {
      await _ready();
      await _plugin.show(
        id: idFor('missed:$callId'),
        title: name.isEmpty ? 'Missed call' : name,
        body: 'Missed voice call',
        payload: payloadFor(chatId, null),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            missedCallChannel,
            _missedCallChannelName,
            channelDescription: "Calls you didn't answer",
            icon: _icon,
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.missedCall,
            when: at,
            showWhen: true,
            autoCancel: true,
            actions: const [
              AndroidNotificationAction(
                actionCallMessage,
                'Message',
                showsUserInterface: true,
                cancelNotification: true,
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      dev.log('Missed call not shown: $e', name: 'ChatNotifications');
    }
  }

  /// Removes [chatId]'s notification (read, opened or answered).
  static Future<void> clear(String chatId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_linesKey(chatId));
      if (!Platform.isAndroid) return;
      await _ready();
      await _plugin.cancel(id: idFor(chatId));
    } catch (e) {
      dev.log('Chat notification not cleared: $e', name: 'ChatNotifications');
    }
  }

  /// A chat notification's Reply or Mark as read button: works in the
  /// app or in the background. Returns false for other notifications or
  /// taps (opening the chat is the app's part).
  static Future<bool> handleAction(NotificationResponse response) async {
    // Every notification button comes through here (the background entry
    // point is shared): a project reminder's is handled by its own code.
    if (await ProjectNotifications.handleAction(response)) return true;
    final target = targetOf(response.payload);
    final action = response.actionId;
    if (target == null || (action != actionReply && action != actionRead)) {
      return false;
    }
    try {
      final me = await _me();
      if (me == null) return true;
      if (action == actionReply) {
        final text = (response.input ?? '').trim();
        if (text.isNotEmpty) await reply(target.chatId, me, text);
      }
      await markRead(target.chatId, me);
    } catch (e) {
      dev.log('Chat action failed: $e', name: 'ChatNotifications');
    }
    await clear(target.chatId);
    return true;
  }

  static Future<String?> _me() async {
    final auth = FirebaseAuth.instance;
    final user =
        auth.currentUser ??
        await auth.authStateChanges().first.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
    return user?.uid;
  }

  static CollectionReference<Map<String, dynamic>> get _chats =>
      FirebaseFirestore.instance.collection(chatsCollection);

  // --------------------------------------------------- the running app

  /// The running app's port. Buttons pressed and pushes that arrive in
  /// the background are handed to it while it runs: Firebase started a
  /// second time in the same process shuts down the app's Firestore (its
  /// live chats and ticks stop updating), so the background never starts
  /// it while the app is there.
  static const appPortName = 'digital_munshi.app';

  static ReceivePort? _appPort;

  /// Sends a reply through the app's chats (set while signed in).
  static Future<bool> Function(String chatId, String id, String text)?
  _sendReply;

  /// Takes buttons and background pushes from the background, in the
  /// app (call once Firebase is ready). [onPush] handles a push's data.
  static void listenInApp({
    required Future<void> Function(Map<String, dynamic> data) onPush,
  }) {
    _appPort?.close();
    final port = ReceivePort();
    _appPort = port;
    IsolateNameServer.removePortNameMapping(appPortName);
    IsolateNameServer.registerPortWithName(port.sendPort, appPortName);
    port.listen((message) {
      if (message is! List || message.length != 3) return;
      final [kind, body, answer] = message;
      if (answer is! SendPort) return;
      // Taken: answered at once, so the background doesn't do it too.
      answer.send(true);
      if (kind == 'action' && body is List && body.length == 3) {
        final [actionId, payload, input] = body;
        unawaited(
          handleAction(
            NotificationResponse(
              notificationResponseType:
                  NotificationResponseType.selectedNotificationAction,
              actionId: actionId as String?,
              payload: payload as String?,
              input: input as String?,
            ),
          ),
        );
      } else if (kind == 'push' && body is Map) {
        unawaited(
          onPush(Map<String, dynamic>.from(body)).catchError(
            (Object e) =>
                dev.log('Push not handled: $e', name: 'ChatNotifications'),
          ),
        );
      }
    });
  }

  /// Hands [kind] work to the running app. False when the app isn't
  /// running (the caller does it itself).
  static Future<bool> _toApp(String kind, Object body) async {
    final app = IsolateNameServer.lookupPortByName(appPortName);
    if (app == null) return false;
    final answer = ReceivePort();
    try {
      app.send([kind, body, answer.sendPort]);
      final taken = await answer.first.timeout(
        const Duration(seconds: 2),
        onTimeout: () => false,
      );
      if (taken == true) return true;
      // Registered by an app that's gone: forget it.
      if (IsolateNameServer.lookupPortByName(appPortName) == app) {
        IsolateNameServer.removePortNameMapping(appPortName);
      }
      return false;
    } catch (e) {
      dev.log('App did not answer: $e', name: 'ChatNotifications');
      return false;
    } finally {
      answer.close();
    }
  }

  /// A button pressed in the background: done by the app if it runs.
  static Future<bool> actionToApp(NotificationResponse response) =>
      _toApp('action', [response.actionId, response.payload, response.input]);

  /// A push that arrived in the background: handled by the app if it runs.
  static Future<bool> pushToApp(Map<String, dynamic> data) =>
      _toApp('push', Map<String, dynamic>.from(data));

  /// The app sends notification replies through [send] (the chat's own
  /// send, so the reply shows in its history at once). [send] returns
  /// false when it can't (the chat isn't loaded). Call [stopReplies] when
  /// the app's chats close.
  static void takeReplies(
    Future<bool> Function(String chatId, String id, String text) send,
  ) => _sendReply = send;

  static void stopReplies() => _sendReply = null;

  /// Sends [text] to [chatId] as [me]. In the app it goes through the
  /// chat's own send (it shows in the chat at once). With the app closed
  /// it's written to this phone's history and sent from here. Offline,
  /// Firestore keeps it and sends it when back online (the app confirms it
  /// then).
  static Future<void> reply(String chatId, String me, String text) async {
    if (!chatId.split('_').contains(me)) return;
    final id = const Uuid().v4();
    final send = _sendReply;
    if (send != null && await send(chatId, id, text)) return;

    final days = await _retentionOf(chatId);
    final doc = ChatMessage.newDoc(
      id: id,
      senderId: me,
      type: ChatMessageType.text,
      text: text,
      retentionDays: days,
      now: DateTime.now(),
    );
    // The history is opened here only with the app closed: the app's own
    // copy of it mustn't be shared, or closing this one would close it.
    // In the app, its sync fetches the reply from the server.
    final store = _appPort == null ? ChatStore(me, shared: false) : null;
    try {
      // In the history first, so the chat shows it even before it's sent.
      try {
        await store?.addPending(chatId, doc);
      } catch (e) {
        dev.log('Reply not kept: $e', name: 'ChatNotifications');
      }
      final sent = await _chats
          .doc(chatId)
          .collection(messagesCollection)
          .doc(id)
          .set(doc)
          .then((_) => true)
          .timeout(const Duration(seconds: 15), onTimeout: () => false);
      if (sent) {
        try {
          await store?.setStatus(chatId, id, ChatSendStatus.sent);
        } catch (e) {
          dev.log('Reply status not kept: $e', name: 'ChatNotifications');
        }
      }
    } finally {
      await store?.close();
    }
  }

  /// The chat's disappearing setting: from the phone's copy of the chat,
  /// else the server's (the default if neither can be read).
  static Future<int> _retentionOf(String chatId) async {
    for (final source in [Source.cache, Source.server]) {
      try {
        final chat = await _chats
            .doc(chatId)
            .get(GetOptions(source: source))
            .timeout(const Duration(seconds: 10));
        final days = (chat.data()?['retentionDays'] as num?)?.toInt();
        if (days != null) return days;
      } catch (_) {
        // Not on the phone, or offline: try the next.
      }
    }
    return defaultChatRetentionDays;
  }

  /// Marks [chatId] read for [me] (blue ticks for the other person).
  static Future<void> markRead(String chatId, String me) async {
    await _chats
        .doc(chatId)
        .update({'readAt.$me': FieldValue.serverTimestamp(), 'unread.$me': 0})
        .timeout(const Duration(seconds: 15), onTimeout: () {});
  }

  // ------------------------------------------------------------ backup

  static int _lastPercent = -1;
  static DateTime _lastShown = DateTime(2000);

  /// Progress updates and its removal, one after another: a late update
  /// can't bring the bar back once it's gone.
  static Future<void> _backupChain = Future.value();

  static Future<void> _inOrder(Future<void> Function() step) {
    final next = _backupChain.then((_) => step());
    _backupChain = next.catchError((_) {});
    return next;
  }

  /// The backup's (or restore's) progress bar: [done] of [total] bytes;
  /// total 0 while it's getting ready. Updated at most once a second, or
  /// when the percent changes. Android only.
  static Future<void> backupProgress({
    required int done,
    required int total,
    bool restoring = false,
  }) async {
    if (!Platform.isAndroid) return;
    final percent = total > 0 ? (done * 100 ~/ total).clamp(0, 100) : -1;
    final now = DateTime.now();
    if (percent == _lastPercent &&
        now.difference(_lastShown) < const Duration(seconds: 1)) {
      return;
    }
    _lastPercent = percent;
    _lastShown = now;
    _last = (done: done, total: total, percent: percent, restoring: restoring);
    // One file can take minutes: shown again each minute meanwhile, so the
    // bar doesn't time out while the backup is still running.
    _keepAlive ??= Timer.periodic(const Duration(minutes: 1), (_) {
      if (_last case final l?) unawaited(_inOrder(() => _showBackup(l)));
    });
    await _inOrder(() => _showBackup(_last!));
  }

  static ({int done, int total, int percent, bool restoring})? _last;
  static Timer? _keepAlive;

  static Future<void> _showBackup(
    ({int done, int total, int percent, bool restoring}) p,
  ) async {
    final (:done, :total, :percent, :restoring) = p;
    try {
      await _ready();
      await _plugin.show(
        id: backupId,
        title: restoring ? 'Restoring chats' : 'Backing up chats',
        body: total > 0
            ? '${fileSizeLabel(done)} of ${fileSizeLabel(total)} ($percent%)'
            : restoring
            ? 'Getting your chats from Google Drive…'
            : 'Preparing backup…',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            backupChannel,
            _backupChannelName,
            channelDescription: 'Progress of chat backups and restores',
            icon: _icon,
            importance: Importance.low,
            priority: Priority.low,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            silent: true,
            showWhen: false,
            showProgress: true,
            maxProgress: 100,
            progress: percent < 0 ? 0 : percent,
            indeterminate: percent < 0,
            category: AndroidNotificationCategory.progress,
            // Gone by itself if the app is stopped mid-way (each update
            // starts this again).
            timeoutAfter: const Duration(minutes: 2).inMilliseconds,
          ),
        ),
      );
    } catch (e) {
      dev.log('Backup progress not shown: $e', name: 'ChatNotifications');
    }
  }

  /// The backup or restore is over: its progress bar goes.
  static Future<void> backupDone() async {
    if (!Platform.isAndroid) return;
    _lastPercent = -1;
    _last = null;
    _keepAlive?.cancel();
    _keepAlive = null;
    await _inOrder(() async {
      try {
        await _ready();
        await _plugin.cancel(id: backupId);
      } catch (e) {
        dev.log('Backup progress not cleared: $e', name: 'ChatNotifications');
      }
    });
  }
}
