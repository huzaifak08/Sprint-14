import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Push types about a chat message: the notification, and the silent push
/// sent instead when the chat is muted.
abstract final class ChatPushType {
  static const message = 'chat.message';
  static const delivery = 'chat.delivery';
}

/// The chat and message time a chat push is about, or null for other
/// pushes (or one missing them).
({String chatId, int createdAt})? chatDeliveryOf(Map<String, dynamic> data) {
  final type = data['type'];
  if (type != ChatPushType.message && type != ChatPushType.delivery) {
    return null;
  }
  final chatId = data['chatId'];
  final createdAt = int.tryParse('${data['createdAt'] ?? ''}');
  if (chatId is! String || chatId.isEmpty || createdAt == null) return null;
  return (chatId: chatId, createdAt: createdAt);
}

/// A chat push reached this phone (app open, in the background or closed):
/// marks the phone as having the message, two grey ticks for the sender,
/// as soon as it's here. The push carries the message's server time.
/// Quietly does nothing for other pushes, when signed out, or when already
/// marked further.
Future<void> markChatDelivered(Map<String, dynamic> data) async {
  final delivery = chatDeliveryOf(data);
  if (delivery == null) return;
  try {
    final user =
        FirebaseAuth.instance.currentUser ??
        await FirebaseAuth.instance.authStateChanges().first.timeout(
          const Duration(seconds: 5),
        );
    final uid = user?.uid;
    if (uid == null || !delivery.chatId.split('_').contains(uid)) return;
    await FirebaseFirestore.instance
        .collection(chatsCollection)
        .doc(delivery.chatId)
        .update({
          'deliveredAt.$uid': Timestamp.fromMillisecondsSinceEpoch(
            delivery.createdAt,
          ),
        });
  } catch (e) {
    // Already marked past it (or offline): nothing to do.
    dev.log('Chat delivery not marked: $e', name: 'ChatDelivery');
  }
}
