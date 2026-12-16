import 'dart:io';
import 'package:call_native/call_native.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';

/// Calls exist only on Android for now (iPhone needs CallKit first).
bool get callsSupported => Platform.isAndroid;

const _bluetoothAskedKey = 'calls.bluetooth_asked';
const _fullScreenAskedKey = 'calls.full_screen_asked';

/// Makes sure a call can use the microphone: explains why the first time,
/// and points to Settings once it's been refused for good. Also asks once
/// for Bluetooth (Android 12+), so a headset can take the call; a "no"
/// there only means no headset.
Future<bool> ensureCallPermissions(BuildContext context) async {
  var mic = await Permission.microphone.status;
  if (!mic.isGranted) {
    if (!context.mounted) return false;
    if (mic.isPermanentlyDenied || mic.isRestricted) {
      await _openSettings(context);
      return false;
    }
    final go = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.mic_rounded),
        title: const Text('Allow the microphone'),
        content: const Text(
          'Calls use your microphone so the other person can hear you. '
          "It's only on during a call, and calls are never recorded.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (go != true) return false;
    mic = await Permission.microphone.request();
    if (!mic.isGranted) {
      if (mic.isPermanentlyDenied && context.mounted) {
        await _openSettings(context);
      } else {
        AppToast.error('Calls need the microphone.');
      }
      return false;
    }
  }
  await _askBluetoothOnce();
  if (context.mounted) await _askRingingOnce(context);
  return true;
}

/// Calls ring with the app closed only through a notification, and over
/// the lock screen only with "full-screen notifications" (Android 14+ asks
/// the user). Asked once; without them calls still ring as a notification
/// (or only with the app open).
Future<void> _askRingingOnce(BuildContext context) async {
  final notifications = await Permission.notification.status;
  if (notifications.isDenied) await Permission.notification.request();
  if (await CallNative.canUseFullScreenIntent()) return;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_fullScreenAskedKey) == true) return;
  await prefs.setBool(_fullScreenAskedKey, true);
  if (!context.mounted) return;
  final open = await showAppDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.phone_in_talk_rounded),
      title: const Text('Ring on the lock screen'),
      content: const Text(
        'So incoming calls fill the screen even when your phone is locked, '
        'allow full-screen notifications for Digital Munshi. Without it, '
        'calls still ring as a notification.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
  if (open == true) await CallNative.openFullScreenIntentSettings();
}

Future<void> _askBluetoothOnce() async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_bluetoothAskedKey) == true) return;
  await prefs.setBool(_bluetoothAskedKey, true);
  if (!(await Permission.bluetoothConnect.status).isGranted) {
    await Permission.bluetoothConnect.request();
  }
}

Future<void> _openSettings(BuildContext context) async {
  final open = await showAppDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.mic_off_rounded),
      title: const Text('Microphone is off'),
      content: const Text(
        'To make and answer calls, allow the microphone for Digital Munshi '
        'in Settings → Permissions.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Open Settings'),
        ),
      ],
    ),
  );
  if (open == true) await openAppSettings();
}
