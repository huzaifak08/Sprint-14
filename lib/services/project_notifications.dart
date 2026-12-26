import 'dart:developer' as dev;
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_stage.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Project reminders and updates in the notification shade (Android draws
/// them itself: the push carries only data, so the day-14 reminder can
/// have a "Mark as applied" button). The server sends them
/// (functions/src/projects.js); iPhone shows the push as it comes.
abstract final class ProjectNotifications {
  static final _plugin = FlutterLocalNotificationsPlugin();

  /// Push types start with this ('project.applyForProduction', ...).
  static const typePrefix = 'project.';

  /// The day-14 reminder, the one with the button.
  static const applyForProduction = 'project.applyForProduction';

  static const actionApplied = 'project_applied';

  static const _payloadPrefix = 'project:';

  /// Set by the running app: marks the stage through its projects (cache,
  /// screen and upload). Without it (app closed) the button writes to
  /// Firestore directly and the app picks the change up when opened.
  static Future<void> Function(String projectId, ProjectStage stage)? inApp;

  /// The project a project notification's [payload] names, or null.
  static String? projectOf(String? payload) {
    if (payload == null || !payload.startsWith(_payloadPrefix)) return null;
    final id = payload.substring(_payloadPrefix.length);
    return id.isEmpty ? null : id;
  }

  /// A notification id for [key], the same in every isolate and run (kept
  /// apart from the chat ids and the app's small ids).
  static int idFor(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return 0x20000000 | (h & 0x0fffffff);
  }

  /// Shows a project push (Android). True when [data] was one, so the
  /// caller shows nothing else for it.
  static Future<bool> showPush(Map<String, dynamic> data) async {
    final type = '${data['type'] ?? ''}';
    if (!type.startsWith(typePrefix)) return false;
    if (!Platform.isAndroid) return true; // iPhone: the system shows it
    final projectId = '${data['projectId'] ?? ''}';
    final key = '${data['notificationId'] ?? '$type$projectId'}';
    try {
      await NotificationCloudService().ensureLocalNotificationsReady();
      await _plugin.show(
        id: idFor(key),
        title: '${data['title'] ?? ''}',
        body: '${data['body'] ?? ''}',
        payload: '$_payloadPrefix$projectId',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            NotificationCloudService.channelId,
            NotificationCloudService.channelName,
            channelDescription: 'Reminders, invites and activity updates',
            icon: '@drawable/ic_stat_notification',
            importance: Importance.high,
            priority: Priority.high,
            styleInformation: BigTextStyleInformation(
              '${data['body'] ?? ''}',
            ),
            actions: [
              if (type == applyForProduction && projectId.isNotEmpty)
                const AndroidNotificationAction(
                  actionApplied,
                  'Mark as applied',
                  cancelNotification: true,
                ),
            ],
          ),
        ),
      );
    } catch (e) {
      dev.log('Project notification not shown: $e', name: 'ProjectNotif');
    }
    return true;
  }

  /// A project notification's "Mark as applied", in the app or in the
  /// background. False for other notifications and plain taps.
  static Future<bool> handleAction(NotificationResponse response) async {
    final projectId = projectOf(response.payload);
    if (projectId == null || response.actionId != actionApplied) return false;
    try {
      final app = inApp;
      if (app != null) {
        await app(projectId, ProjectStage.productionApplied);
      } else {
        await _markInCloud(projectId, ProjectStage.productionApplied);
      }
    } catch (e) {
      dev.log('Mark as applied failed: $e', name: 'ProjectNotif');
    }
    return true;
  }

  /// With the app closed: [stage] reached today, written straight to the
  /// project's document (unless it was already).
  static Future<void> _markInCloud(String projectId, ProjectStage stage) async {
    // Started in the background: the session is restored a moment later.
    final auth = FirebaseAuth.instance;
    final user =
        auth.currentUser ??
        await auth.authStateChanges().first.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
    final uid = user?.uid;
    if (uid == null) return;
    final doc = FirebaseFirestore.instance
        .collection(usersCollection)
        .doc(uid)
        .collection(projectsCollection)
        .doc(projectId);
    await FirebaseFirestore.instance
        .runTransaction((tx) async {
          final snap = await tx.get(doc);
          final data = snap.data();
          if (data == null) return;
          final project = ProjectModel.fromMap({...data, 'id': snap.id});
          if (project.reached(stage)) return;
          final now = DateTime.now();
          final next = project.withStageDate(stage, now);
          tx.update(doc, {
            'stageDates.${stage.id}': Timestamp.fromDate(now),
            'stage': next.currentStage.id,
            'updatedAt': Timestamp.fromDate(now),
          });
        })
        .timeout(const Duration(seconds: 20));
  }
}
