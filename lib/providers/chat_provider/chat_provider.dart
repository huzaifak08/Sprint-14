import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/services/chat_service.dart';
import 'package:digital_munshi/services/presence_service.dart';

final chatServiceProvider = Provider<ChatService>((ref) => ChatService());

/// The signed-in user's id, or '' when signed out.
final myUidProvider = Provider<String>(
  (ref) => ref.watch(authControllerProvider).value?.uid ?? '',
);

/// All of the user's chats, newest activity first.
final chatsProvider = StreamProvider<List<ChatThread>>((ref) {
  final me = ref.watch(myUidProvider);
  if (me.isEmpty) return Stream.value(const []);
  return ref.watch(chatServiceProvider).streamChats(me);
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
  return chats.fold(0, (sum, c) => sum + c.unreadFor(me));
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
