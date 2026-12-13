import 'package:flutter/foundation.dart';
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

/// Which messages of a chat to show: the latest [limit].
typedef ChatPage = ({String chatId, int limit});

final chatMessagesProvider = StreamProvider.autoDispose
    .family<ChatMessages, ChatPage>((ref, page) {
      return ref
          .watch(chatServiceProvider)
          .streamMessages(page.chatId, limit: page.limit);
    });

/// The chat on screen right now, so its pushes aren't shown on top of it.
abstract final class ChatPresence {
  static String? openChatId;

  /// The chat screen on top of the app, even while the app is in the
  /// background (a tapped notification for it scrolls instead of opening
  /// another copy).
  static String? routeChatId;

  /// A message to scroll to in the open chat (a tapped notification).
  static final focusRequest = ValueNotifier<String?>(null);
}

/// Someone's online status, live.
final presenceProvider = StreamProvider.autoDispose.family<Presence, String>(
  (ref, uid) => PresenceService.instance.watch(uid),
);
