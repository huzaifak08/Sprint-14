import 'dart:developer' as dev;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:workmanager/workmanager.dart';
import 'package:digital_munshi/services/chat_backup/chat_backup.dart';

/// Runs in the background (Android WorkManager): backs up the signed-in
/// account's chats if a backup is due. Always reports success, so a
/// failure waits for the next check instead of retrying at once.
@pragma('vm:entry-point')
void chatBackupDispatcher() {
  Workmanager().executeTask((task, _) async {
    if (task != ChatBackup.taskName) return true;
    try {
      await Firebase.initializeApp();
      final auth = FirebaseAuth.instance;
      final user =
          auth.currentUser ??
          await auth.authStateChanges().first.timeout(
            const Duration(seconds: 10),
            onTimeout: () => null,
          );
      if (user == null) return true;
      await ChatBackup.instance.runIfDue(user.uid, background: true);
    } catch (e) {
      dev.log('Background backup failed: $e', name: 'ChatBackup');
    }
    return true;
  });
}
