import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/services/presence_service.dart';
import 'package:digital_munshi/views/chat_views/chat_view.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

/// "Today", "Yesterday", "Monday", or "12 Mar 2026".
String chatDayLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEEE').format(t);
  if (t.year == n.year) return DateFormat('d MMM').format(t);
  return DateFormat('d MMM yyyy').format(t);
}

/// Time in the chat list: "3:05 PM", "Yesterday", "Mon", "12/03/26".
String chatListTime(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final diff = DateTime(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (diff == 0) return DateFormat('h:mm a').format(t);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEE').format(t);
  return DateFormat('dd/MM/yy').format(t);
}

String chatClock(DateTime t) => DateFormat('h:mm a').format(t);

/// A person's display name from their profile ('' while loading).
String chatNameOf(WidgetRef ref, String uid) {
  final user = ref.watch(userProvider(uid)).value;
  if (user == null) return '';
  return user.name.isNotEmpty ? user.name : user.email;
}

/// Green, for "online".
const onlineGreen = Color(0xFF30D158);

/// "Online", "last seen today at 3:05 PM", "last seen 12 Mar", or ''.
String lastSeenLabel(Presence p, {DateTime? now}) {
  final n = now ?? DateTime.now();
  if (p.isOnlineAt(n)) return 'Online';
  final t = p.lastActiveAt;
  if (t == null) return '';
  final day = chatDayLabel(t, now: n);
  if (day == 'Today' || day == 'Yesterday') {
    return 'last seen ${day.toLowerCase()} at ${chatClock(t)}';
  }
  return 'last seen $day';
}

/// Round profile picture of [uid], with an optional accent ring (unread)
/// and a green dot while they're online.
class ChatAvatar extends ConsumerWidget {
  final String uid;
  final double size;
  final bool ring;
  final bool showPresence;

  const ChatAvatar({
    super.key,
    required this.uid,
    this.size = 44,
    this.ring = false,
    this.showPresence = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final avatar = _ringed(context, ref);
    if (!showPresence) return avatar;
    final online =
        ref.watch(presenceProvider(uid)).value?.isOnlineAt(DateTime.now()) ??
        false;
    final theme = Theme.of(context);
    final dot = (size * 0.27).clamp(10.0, 16.0);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        Positioned(
          right: ring ? 2 : 0,
          bottom: ring ? 2 : 0,
          child: AnimatedScale(
            scale: online ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutBack,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: onlineGreen,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isGlass(theme)
                      ? const Color(0xFF16161C)
                      : theme.scaffoldBackgroundColor,
                  width: 2.5,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _ringed(BuildContext context, WidgetRef ref) {
    final user = ref.watch(userProvider(uid)).value;
    final name = user?.name ?? '';
    final avatar = AppNetworkImage(
      path: user?.profilePic,
      size: size,
      isCircle: true,
      fallbackLetter: name.isNotEmpty ? name[0] : '•',
    );
    if (!ring) return avatar;
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: isGlass(theme)
            ? glassAccentGradient
            : LinearGradient(
                colors: [
                  theme.colorScheme.primary,
                  theme.colorScheme.primary.withValues(alpha: 0.6),
                ],
              ),
      ),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isGlass(theme)
              ? const Color(0xFF05060A)
              : theme.scaffoldBackgroundColor,
        ),
        child: avatar,
      ),
    );
  }
}

/// Shows a conversation, at [focusMessageId] if given: as a new screen, or
/// on the Chats page of the Windows app.
Future<void> showChat(
  BuildContext context, {
  required String chatId,
  required String otherId,
  String? focusMessageId,
}) async {
  if (DesktopExtras.app != null) {
    DesktopExtras.chats.show(chatId, otherId, messageId: focusMessageId);
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ChatView(
        chatId: chatId,
        otherId: otherId,
        focusMessageId: focusMessageId,
      ),
    ),
  );
}

/// Opens the chat with [otherId], creating it through [businessId] (a
/// business both belong to) the first time.
Future<void> openChatWith(
  BuildContext context,
  WidgetRef ref, {
  required String otherId,
  required String businessId,
}) async {
  final me = ref.read(myUidProvider);
  if (me.isEmpty || otherId == me) return;
  final chatId = ChatThread.idFor(me, otherId);
  final known = ref.read(chatThreadProvider(chatId)) != null;
  if (!known) {
    try {
      await ref
          .read(chatServiceProvider)
          .openChat(me: me, other: otherId, businessId: businessId);
    } catch (e) {
      AppToast.error(
        "Couldn't start the chat. Check your connection and try again.",
      );
      return;
    }
  }
  if (!context.mounted) return;
  await showChat(context, chatId: chatId, otherId: otherId);
}

/// Small round "message" button for team member tiles.
class MessageMemberButton extends StatelessWidget {
  final VoidCallback onPressed;
  const MessageMemberButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: 'Message',
      child: Material(
        color: theme.colorScheme.primary.withValues(alpha: 0.12),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: Icon(
              Icons.chat_bubble_outline_rounded,
              size: 19,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows [builder] with typing = true for a few seconds after each new
/// "typing" [stamp] arrives. Timed on this phone (not the stamp's server
/// time), so clock differences between phones don't matter.
class TypingGate extends StatefulWidget {
  final DateTime? stamp;
  final Widget Function(BuildContext context, bool typing) builder;

  const TypingGate({super.key, required this.stamp, required this.builder});

  /// How long one stamp keeps "typing…" on screen (the sender refreshes it
  /// every few seconds while typing).
  static const showFor = Duration(seconds: 6);

  @override
  State<TypingGate> createState() => _TypingGateState();
}

class _TypingGateState extends State<TypingGate> {
  Timer? _timer;
  bool _typing = false;

  @override
  void initState() {
    super.initState();
    _apply(widget.stamp, initial: true);
  }

  @override
  void didUpdateWidget(TypingGate old) {
    super.didUpdateWidget(old);
    if (widget.stamp != old.stamp) _apply(widget.stamp);
  }

  void _apply(DateTime? stamp, {bool initial = false}) {
    _timer?.cancel();
    // An old stamp left behind (app closed mid-typing) shows nothing.
    final fresh =
        stamp != null &&
        (!initial ||
            DateTime.now().difference(stamp).abs() < TypingGate.showFor);
    _typing = fresh;
    if (fresh) {
      _timer = Timer(TypingGate.showFor, () {
        if (mounted) setState(() => _typing = false);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _typing);
}

/// Three dots rising one after another.
class TypingDots extends StatefulWidget {
  final Color color;
  final double size;
  const TypingDots({super.key, required this.color, this.size = 7});

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) SizedBox(width: widget.size * 0.6),
            _dot(i),
          ],
        ],
      ),
    );
  }

  Widget _dot(int i) {
    // Each dot rises in its own third of the cycle.
    final t = ((_c.value - i * 0.18) % 1.0);
    final lift = t < 0.4 ? math.sin(t / 0.4 * math.pi) : 0.0;
    return Transform.translate(
      offset: Offset(0, -lift * widget.size * 0.7),
      child: Opacity(
        opacity: 0.45 + 0.55 * lift,
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}
