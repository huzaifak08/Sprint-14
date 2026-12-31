import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/cache/chat/chat_store.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/services/chat_backup/chat_backup.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/chat_sync.dart';
import 'package:digital_munshi/services/presence_service.dart';

/// The signed-in user's id, or '' when signed out.
final myUidProvider = Provider<String>(
  (ref) => ref.watch(authControllerProvider).value?.uid ?? '',
);

/// The signed-in account's chat history on this phone (null when signed
/// out). Closed on sign-out and kept for the next sign-in.
final chatStoreProvider = Provider<ChatStore?>((ref) {
  final me = ref.watch(myUidProvider);
  if (me.isEmpty) return null;
  final store = ChatStore(me);
  // Photos, voice notes, videos and documents kept with the history.
  ChatMedia.instance.bind(me, store: store);
  // Backs up to Drive when one is due.
  if (ChatBackup.supported) ChatBackup.instance.bind(me, store: store);
  ref.onDispose(() {
    ChatMedia.instance.unbind();
    ChatBackup.instance.unbind();
    store.close();
  });
  return store;
});

final chatServiceProvider = Provider<ChatService>(
  (ref) => ChatService(store: ref.watch(chatStoreProvider)),
);

/// Keeps the history up to date with the server while signed in.
final chatSyncProvider = Provider<ChatSync?>((ref) {
  final store = ref.watch(chatStoreProvider);
  if (store == null) return null;
  final sync = ChatSync(
    me: store.uid,
    store: store,
    isOnScreen: (chatId) => ChatPresence.openChatId == chatId,
  );
  sync.start();
  // Replies typed in a chat notification go through the app's own send,
  // so they show in the chat at once.
  final service = ChatService(store: store);
  ChatNotifications.takeReplies((chatId, id, text) async {
    final chats =
        sync.current ??
        await sync.threads.first.timeout(
          const Duration(seconds: 2),
          onTimeout: () => const [],
        );
    final chat = chats.where((c) => c.id == chatId).firstOrNull;
    if (chat == null) return false;
    service.sendText(chat: chat, me: store.uid, text: text, id: id);
    return true;
  });
  ref.onDispose(() {
    ChatNotifications.stopReplies();
    sync.dispose();
  });
  return sync;
});

/// All of the user's chats, newest activity first, archived ones last.
final chatsProvider = StreamProvider<List<ChatThread>>((ref) {
  final sync = ref.watch(chatSyncProvider);
  if (sync == null) return Stream.value(const []);
  return sync.threads;
});

/// Messages in the history containing [query] (any case), newest first.
final chatSearchProvider = FutureProvider.autoDispose
    .family<List<ChatSearchHit>, String>((ref, query) async {
      final store = ref.watch(chatStoreProvider);
      if (store == null || query.trim().length < 2) return const [];
      return store.search(query);
    });

/// One chat, kept live from the chat list.
final chatThreadProvider = Provider.family<ChatThread?, String>((ref, chatId) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats.where((c) => c.id == chatId).firstOrNull;
});

/// Unread messages across all chats (badge on the Chats tab).
final chatUnreadCountProvider = Provider<int>((ref) {
  final me = ref.watch(myUidProvider);
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats
      .where((c) => !c.archived)
      .fold(0, (sum, c) => sum + c.unreadFor(me));
});

/// An open chat screen, registered with [ChatPresence].
class ChatScreenEntry {
  final String chatId;

  /// Nothing is on top of its screen (kept current by the screen).
  bool isTop = true;

  ChatScreenEntry(this.chatId);
}

/// A message to scroll to in an open chat (a tapped notification).
typedef ChatFocus = ({String chatId, String messageId});

/// Which chat screens are open, so pushes for the chat on screen aren't
/// shown on top of it and a tapped push scrolls the right one.
abstract final class ChatPresence {
  static final _open = <ChatScreenEntry>[];

  /// A chat screen opened; call [leave] with the result when it closes.
  static ChatScreenEntry enter(String chatId) {
    final entry = ChatScreenEntry(chatId);
    _open.add(entry);
    return entry;
  }

  static void leave(ChatScreenEntry entry) => _open.remove(entry);

  /// The chat whose screen is on top, even while the app is in the
  /// background (a tapped notification for it scrolls instead of opening
  /// another copy). Null when another screen covers it.
  static String? get routeChatId =>
      _open.where((e) => e.isTop).lastOrNull?.chatId;

  /// The chat on screen right now: on top, with the app in front.
  static String? get openChatId {
    final state = WidgetsBinding.instance.lifecycleState;
    final visible =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    return visible ? routeChatId : null;
  }

  static final focusRequest = ValueNotifier<ChatFocus?>(null);
}

/// Someone's online status, live.
final presenceProvider = StreamProvider.autoDispose.family<Presence, String>(
  (ref, uid) => PresenceService.instance.watch(uid),
);
