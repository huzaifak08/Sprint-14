import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// A chat push arrived while the app was closed: marks this phone as having
/// the message (two grey ticks for the sender), without opening the app.
/// The push carries the message's server time. Quietly does nothing for
/// other pushes, when signed out, or when already marked further.
Future<void> markChatDelivered(Map<String, dynamic> data) async {
  if (data['type'] != 'chat.message') return;
  final chatId = data['chatId'];
  final createdAt = int.tryParse('${data['createdAt'] ?? ''}');
  if (chatId is! String || chatId.isEmpty || createdAt == null) return;
  try {
    final user =
        FirebaseAuth.instance.currentUser ??
        await FirebaseAuth.instance.authStateChanges().first.timeout(
          const Duration(seconds: 5),
        );
    final uid = user?.uid;
    if (uid == null || !chatId.split('_').contains(uid)) return;
    await FirebaseFirestore.instance
        .collection(chatsCollection)
        .doc(chatId)
        .update({
          'deliveredAt.$uid': Timestamp.fromMillisecondsSinceEpoch(createdAt),
        });
  } catch (e) {
    // Already marked past it (or offline): nothing to do.
    dev.log('Chat delivery not marked: $e', name: 'ChatDelivery');
  }
}
