import 'dart:io';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';

/// Calls exist only on Android for now (iPhone needs CallKit first).
bool get callsSupported => Platform.isAndroid;

const _bluetoothAskedKey = 'calls.bluetooth_asked';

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
  return true;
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
