import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/services/chat_video_service.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';
import 'package:digital_munshi/views/chat_views/components/message_widgets.dart';

// ------------------------------------------------------------ shared bits

class _SheetTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  const _SheetTitle(this.title, {this.subtitle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? hint;
  final Color? color;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.hint,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final fg = color ?? Theme.of(context).colorScheme.onSurface;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: Icon(icon, color: fg),
      title: Text(
        label,
        style: TextStyle(color: fg, fontWeight: FontWeight.w600),
      ),
      trailing: hint == null
          ? null
          : Text(
              hint!,
              style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.5)),
            ),
      onTap: onTap,
    );
  }
}

// ------------------------------------------------------------ message actions

enum MessageAction { reply, copy, edit, deleteForMe, deleteForEveryone }

Future<MessageAction?> showMessageActions(
  BuildContext context, {
  required ChatMessage message,

  /// Shown at the top instead of the message's own text.
  String? preview,
  required bool canReply,
  required bool canCopy,
  required bool canEdit,
  required int editMinutesLeft,
  required bool canDeleteForEveryone,
}) {
  return showAppSheet<MessageAction>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      void pick(MessageAction a) => Navigator.pop(ctx, a);
      final red = Theme.of(ctx).colorScheme.error;
      final shown = preview ?? message.snippet;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (shown.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  shown,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(
                      ctx,
                    ).colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            if (canReply)
              _ActionTile(
                icon: Icons.reply_rounded,
                label: 'Reply',
                onTap: () => pick(MessageAction.reply),
              ),
            if (canCopy)
              _ActionTile(
                icon: Icons.copy_rounded,
                label: 'Copy',
                onTap: () => pick(MessageAction.copy),
              ),
            if (canEdit)
              _ActionTile(
                icon: Icons.edit_outlined,
                label: 'Edit',
                hint: '${editMinutesLeft.clamp(1, 60)} min left',
                onTap: () => pick(MessageAction.edit),
              ),
            _ActionTile(
              icon: Icons.delete_outline_rounded,
              label: 'Delete for me',
              color: red,
              onTap: () => pick(MessageAction.deleteForMe),
            ),
            if (canDeleteForEveryone)
              _ActionTile(
                icon: Icons.delete_forever_outlined,
                label: 'Delete for everyone',
                color: red,
                onTap: () => pick(MessageAction.deleteForEveryone),
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

Future<bool?> confirmDeleteForEveryone(BuildContext context) {
  return showAppDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete for everyone?'),
      content: const Text(
        'The message is removed for both of you. This can’t be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(ctx).colorScheme.error,
          ),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------ attach

enum ChatAttachment { camera, photos, video, document, product }

/// From the camera: a photo or a video.
enum CameraCapture { photo, video }

Future<CameraCapture?> showCameraSheet(BuildContext context) {
  return showAppSheet<CameraCapture>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      Widget tile(
        CameraCapture value,
        IconData icon,
        String title,
        String subtitle,
        List<Color> colors,
      ) {
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(subtitle),
          onTap: () => Navigator.pop(ctx, value),
        );
      }

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _SheetTitle('Camera'),
            tile(
              CameraCapture.photo,
              Icons.photo_camera_rounded,
              'Take a photo',
              'Snap and send a picture',
              const [Color(0xFFFF375F), Color(0xFFFF9F0A)],
            ),
            tile(
              CameraCapture.video,
              Icons.videocam_rounded,
              'Record a video',
              'Up to ${ChatVideoLimits.maxDuration.inMinutes} minutes',
              const [Color(0xFF30D158), Color(0xFF00C7BE)],
            ),
            const SizedBox(height: 12),
          ],
        ),
      );
    },
  );
}

/// What to send: a photo or video from the camera, a photo or video from
/// the gallery, a document, or a product.
Future<ChatAttachment?> showAttachSheet(BuildContext context) {
  return showAppSheet<ChatAttachment>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final glass = isGlass(theme);
      Widget option(
        ChatAttachment value,
        IconData icon,
        String label,
        List<Color> colors,
      ) {
        return Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => Navigator.pop(ctx, value),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: colors,
                      ),
                    ),
                    child: Icon(icon, color: Colors.white, size: 26),
                  ),
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      final primary = theme.colorScheme.primary;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Row(
            children: [
              if (isPhoneApp)
                option(
                  ChatAttachment.camera,
                  Icons.photo_camera_rounded,
                  'Camera',
                  const [Color(0xFFFF375F), Color(0xFFFF9F0A)],
                ),
              option(
                ChatAttachment.photos,
                Icons.photo_library_rounded,
                'Photos',
                const [Color(0xFF5E5CE6), Color(0xFFBF5AF2)],
              ),
              option(
                ChatAttachment.video,
                Icons.videocam_rounded,
                'Video',
                const [Color(0xFF30D158), Color(0xFF00C7BE)],
              ),
              option(
                ChatAttachment.document,
                Icons.description_rounded,
                'Document',
                const [Color(0xFF0A84FF), Color(0xFF5AC8FA)],
              ),
              option(
                ChatAttachment.product,
                Icons.inventory_2_rounded,
                'Product',
                glass
                    ? const [Color(0xFF0A84FF), Color(0xFF64D2FF)]
                    : [primary, primary.withValues(alpha: 0.65)],
              ),
            ],
          ),
        ),
      );
    },
  );
}

// ------------------------------------------------------------ retention

Future<int?> showRetentionSheet(BuildContext context, int current) {
  return showAppSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final accent = isGlass(theme)
          ? const Color(0xFF0A84FF)
          : theme.colorScheme.primary;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _SheetTitle(
              'Disappearing messages',
              subtitle:
                  'New messages are deleted from both phones after this '
                  'time. Off keeps them in your chat history.',
            ),
            for (final days in chatRetentionOptions)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: Icon(
                  days == current
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: days == current ? accent : null,
                ),
                title: Text(
                  retentionLabel(days),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(switch (days) {
                  0 => 'Messages stay on your phones',
                  1 => 'For quick, short-lived talk',
                  7 => 'Keeps this week’s conversation',
                  _ => 'Keeps this month’s conversation',
                }),
                onTap: () => Navigator.pop(ctx, days),
              ),
            const SizedBox(height: 12),
          ],
        ),
      );
    },
  );
}

// ------------------------------------------------------------ products

/// Businesses I'm in that [otherId] is in too, where I can see products.
List<BusinessModel> _sharedBusinesses(WidgetRef ref, String otherId) {
  final businesses = ref.watch(businessProvider).value ?? const [];
  return businesses.where((b) {
    final theirs = b.ownerId == otherId || b.participantIds.contains(otherId);
    return theirs &&
        ref.watch(businessAccessProvider(b.id)).can(Permission.productsView);
  }).toList();
}

/// Picks a product to share with [otherId], from businesses both are in.
Future<SharedProduct?> showProductPicker(
  BuildContext context, {
  required String otherId,
}) {
  return showAppSheet<SharedProduct>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _ProductPicker(otherId: otherId),
  );
}

class _ProductPicker extends ConsumerStatefulWidget {
  final String otherId;
  const _ProductPicker({required this.otherId});

  @override
  ConsumerState<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends ConsumerState<_ProductPicker> {
  String? _businessId;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final businesses = _sharedBusinesses(ref, widget.otherId);
    final business =
        businesses.where((b) => b.id == _businessId).firstOrNull ??
        businesses.firstOrNull;
    final products = business == null
        ? const []
        : (ref.watch(productProvider(business.id)).value ?? const [])
              .where((p) => !p.isDeleted)
              .where(
                (p) => p.title.toLowerCase().contains(_query.toLowerCase()),
              )
              .toList();

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SheetTitle(
            'Share a product',
            subtitle: 'They see its name, price and business. Never the cost.',
          ),
          if (businesses.length > 1)
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final b in businesses)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(b.name),
                        selected: b.id == business?.id,
                        onSelected: (_) => setState(() => _businessId = b.id),
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: TextField(
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: const InputDecoration(
                hintText: 'Search products',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: business == null
                ? const _Empty(
                    icon: Icons.storefront_outlined,
                    title: 'No shared products',
                    body:
                        'You can share products from a business you both '
                        'belong to.',
                  )
                : products.isEmpty
                ? const _Empty(
                    icon: Icons.inventory_2_outlined,
                    title: 'No products found',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                    itemCount: products.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final p = products[i];
                      final shared = SharedProduct(
                        productId: p.id,
                        businessId: business.id,
                        businessName: business.name,
                        title: p.title,
                        price: p.msrpPrice,
                        currency: business.currency,
                        unitType: p.unitType,
                        classification: p.classification,
                      );
                      return Material(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.04,
                        ),
                        borderRadius: BorderRadius.circular(16),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          title: Text(
                            p.title,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(ProductShareCard.priceText(shared)),
                          trailing: const Icon(Icons.send_rounded, size: 20),
                          onTap: () => Navigator.pop(context, shared),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// A shared product, larger. Returns true for "Ask about this".
Future<bool?> showSharedProductSheet(
  BuildContext context,
  SharedProduct product,
) {
  return showAppSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(child: ProductShareCard(product: product)),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: const Icon(Icons.reply_rounded),
                label: const Text('Ask about this'),
                onPressed: () => Navigator.pop(ctx, true),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------ new chat

/// Who to chat with, and through which shared business.
typedef ChatPick = ({String uid, String businessId});

/// Everyone the user shares a business with, to start a chat.
Future<ChatPick?> showNewChatSheet(BuildContext context) {
  return showAppSheet<ChatPick>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const _NewChatSheet(),
  );
}

class _NewChatSheet extends ConsumerStatefulWidget {
  const _NewChatSheet();

  @override
  ConsumerState<_NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends ConsumerState<_NewChatSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final me = ref.watch(myUidProvider);
    final businesses = ref.watch(businessProvider).value ?? const [];

    // Each person once, with the businesses we share.
    final people = <String, List<BusinessModel>>{};
    for (final b in businesses) {
      for (final uid in {b.ownerId, ...b.participantIds}) {
        if (uid.isEmpty || uid == me) continue;
        (people[uid] ??= []).add(b);
      }
    }
    final q = _query.toLowerCase();
    final rows =
        people.entries
            .map(
              (e) => (uid: e.key, name: chatNameOf(ref, e.key), via: e.value),
            )
            .where((p) => q.isEmpty || p.name.toLowerCase().contains(q))
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SheetTitle(
            'New message',
            subtitle: 'Chat with anyone from your businesses.',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _query = v.trim()),
              decoration: const InputDecoration(
                hintText: 'Search people',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
              ),
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const _Empty(
                    icon: Icons.groups_2_outlined,
                    title: 'No one here yet',
                    body:
                        'Invite people to your business from Team, then chat '
                        'with them here.',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final p = rows[i];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 2,
                        ),
                        // Presence is shared only once you have a chat.
                        leading: ChatAvatar(
                          uid: p.uid,
                          size: 46,
                          showPresence:
                              ref.watch(
                                chatThreadProvider(ChatThread.idFor(me, p.uid)),
                              ) !=
                              null,
                        ),
                        title: Text(
                          p.name.isEmpty ? '…' : p.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          p.via.map((b) => b.name).join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                        trailing: const Icon(Icons.chat_bubble_outline_rounded),
                        onTap: () => Navigator.pop(context, (
                          uid: p.uid,
                          businessId: p.via.first.id,
                        )),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  const _Empty({required this.icon, required this.title, this.body});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 48,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool?> confirmClearChat(BuildContext context) {
  return showAppDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Clear this chat?'),
      content: Text(
        'Every message is deleted from $thisDevice. The other person keeps '
        'theirs. This can’t be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(ctx).colorScheme.error,
          ),
          child: const Text('Clear chat'),
        ),
      ],
    ),
  );
}

/// Unblocks the other person, or blocks them once that's confirmed.
Future<void> toggleBlocked(
  BuildContext context,
  WidgetRef ref,
  ChatThread chat,
) async {
  final me = ref.read(myUidProvider);
  final service = ref.read(chatServiceProvider);
  final block = !chat.isBlockedBy(me);
  if (block) {
    final name = chatNameOf(ref, chat.otherId(me));
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Block ${name.isEmpty ? 'this person' : name}?'),
        content: const Text(
          'Neither of you can send messages or call in this chat until you '
          'unblock them. Your messages stay, and nothing changes in your '
          'business.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Block'),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  try {
    await service.setBlocked(chat.id, me, block);
  } catch (_) {
    AppToast.error(block ? "Couldn't block them." : "Couldn't unblock them.");
  }
}

Future<bool?> confirmDeleteArchivedChat(BuildContext context) {
  return showAppDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete this chat?'),
      content: Text(
        'The chat and all its messages are deleted from $thisDevice. This '
        'can’t be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(ctx).colorScheme.error,
          ),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
}
