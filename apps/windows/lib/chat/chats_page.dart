import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/views/chat_views/chat_view.dart';
import 'package:digital_munshi/views/chat_views/chats_view.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

/// The phone's chat list and conversation, side by side.
class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  final _chats = DesktopExtras.chats;

  /// Where the open conversation starts; null: at the newest message.
  late String? _startAt = _chats.takeMessageId();

  @override
  void initState() {
    super.initState();
    _chats.addListener(_changed);
  }

  @override
  void dispose() {
    _chats.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final messageId = _chats.takeMessageId();
    final chatId = _chats.open?.chatId;
    if (messageId != null &&
        chatId != null &&
        ChatPresence.routeChatId == chatId) {
      ChatPresence.focusRequest.value = (chatId: chatId, messageId: messageId);
    }
    setState(() => _startAt = messageId);
  }

  @override
  Widget build(BuildContext context) {
    final open = _chats.open;
    return LayoutBuilder(
      builder: (context, page) => Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            SizedBox(
              width: page.maxWidth < 900 ? 290 : 350,
              child: _Pane(
                pages: [
                  MaterialPage(child: ChatsView(openChatId: open?.chatId)),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _Pane(
                pages: [
                  const MaterialPage(child: _NothingOpen()),
                  if (open != null)
                    _ConversationPage(
                      key: ValueKey(open.chatId),
                      child: ChatView(
                        chatId: open.chatId,
                        otherId: open.otherId,
                        focusMessageId: _startAt,
                      ),
                    ),
                ],
                onClosed: (page) {
                  if (page.key == ValueKey(_chats.open?.chatId)) _chats.close();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A part of the page that the phone's screens take for a whole screen: what
/// they open, opens inside it.
class _Pane extends StatelessWidget {
  final List<Page<void>> pages;
  final ValueChanged<Page<Object?>>? onClosed;
  const _Pane({required this.pages, this.onClosed});

  @override
  Widget build(BuildContext context) => GlassBlur(
    borderRadius: const BorderRadius.all(Radius.circular(20)),
    overContent: false,
    child: LayoutBuilder(
      builder: (context, pane) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          // Bubbles are a part of this wide; lines get hard to read if they
          // grow with a big window.
          size: Size(min(pane.maxWidth, 720), pane.maxHeight),
        ),
        child: Navigator(pages: pages, onDidRemovePage: onClosed ?? (_) {}),
      ),
    ),
  );
}

/// Shown at once, and without a back arrow: the list is beside it.
class _ConversationPage extends Page<void> {
  final Widget child;
  const _ConversationPage({required this.child, super.key});

  @override
  Route<void> createRoute(BuildContext context) => _ConversationRoute(this);
}

class _ConversationRoute extends PageRouteBuilder<void> {
  _ConversationRoute(_ConversationPage page)
    : super(
        settings: page,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => page.child,
      );

  @override
  bool get impliesAppBarDismissal => false;
}

class _NothingOpen extends StatelessWidget {
  const _NothingOpen();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).hintColor;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.forum_outlined, size: 44, color: color),
          const SizedBox(height: 12),
          Text('Choose a chat', style: TextStyle(color: color)),
        ],
      ),
    );
  }
}

/// The number beside "Chats" in the menu.
class UnreadChats extends ConsumerWidget {
  const UnreadChats({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(chatUnreadCountProvider);
    if (count == 0) return const SizedBox.shrink();
    return Badge(
      label: Text(count > 99 ? '99+' : '$count'),
      backgroundColor: const Color(0xFF0A84FF),
      textColor: Colors.white,
    );
  }
}
