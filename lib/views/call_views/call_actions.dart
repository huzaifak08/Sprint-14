import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/call_model.dart';
import 'package:digital_munshi/providers/call_provider/call_controller.dart';
import 'package:digital_munshi/views/call_views/call_permissions.dart';

/// Calls [peer] in chat [chatId] (the call button in a chat, and later
/// calling back from a call entry): checks the microphone, then starts.
Future<void> startVoiceCall(
  BuildContext context,
  WidgetRef ref,
  CallPeer peer,
  String chatId,
) async {
  final calls = ref.read(callControllerProvider.notifier);
  if (calls.busy) {
    AppToast.info("You're already in a call.");
    return;
  }
  if (!await ensureCallPermissions(context)) return;
  await calls.start(peer, chatId);
}
