import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart'; // Contains centralized firestore / collection tags
import 'package:digital_munshi/models/notification_model.dart';

class NotificationService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  /// Helper getter to point directly to a user's private notification collection hub
  /// Path Matrix: /users/{userId}/notifications
  CollectionReference<Map<String, dynamic>> _getNotificationRef(String userId) {
    return _firestore
        .collection(usersCollection)
        .doc(userId)
        .collection(notificationsCollection);
  }

  /// --- 1. SYNC READ STATE ---
  /// Uploads "read" changes. Notifications themselves are written only by
  /// Cloud Functions; the rules let the user change nothing else.
  Future<bool> saveOrUpdateNotification(NotificationModel notification) async {
    try {
      await _getNotificationRef(
        notification.userId,
      ).doc(notification.id).update(notification.toReadStateMap());
      return true;
    } on FirebaseException catch (e) {
      // Gone from the cloud (deleted elsewhere): nothing left to update.
      if (e.code == 'not-found') return true;
      dev.log(
        "Cloud Notification Write Crash: $e",
        name: "NotificationService",
      );
      return false;
    }
  }

  /// --- 2. FETCH ALL HISTORICAL LOGS ---
  /// One-shot fallback download call used to seed empty local SQLite caches
  Future<List<NotificationModel>> fetchNotifications(String userId) async {
    try {
      dev.log(
        "Downloading cloud notification database logs for user: $userId",
        name: "NotificationService",
      );

      final snapshot = await _getNotificationRef(
        userId,
      ).orderBy('createdAt', descending: true).limit(10).get();

      return snapshot.docs
          .map((doc) => NotificationModel.fromMap(doc.data()))
          .toList();
    } catch (e) {
      dev.log(
        "Failed fetching historical logs out of Firestore cloud: $e",
        name: "NotificationService",
      );
      throw Exception("Cloud communication breakdown: $e");
    }
  }

  /// --- 3. PERMANENT REMOVAL (HARD DELETE) ---
  /// Removes document frame completely from server clusters once localized soft flags clear
  Future<bool> deleteNotificationData({
    required String userId,
    required String notificationId,
  }) async {
    try {
      dev.log(
        "Purging cloud notification node: $notificationId",
        name: "NotificationService",
      );

      await _getNotificationRef(userId).doc(notificationId).delete();
      return true;
    } catch (e) {
      dev.log(
        "Failed executing hard delete on target notification index: $e",
        name: "NotificationService",
      );
      return false;
    }
  }

  /// --- 4. REAL-TIME IN-APP LISTENER STREAM ---
  /// Streams live incoming notification documents directly into the app view layers while active
  Stream<List<NotificationModel>> streamUserNotifications(String userId) {
    return _getNotificationRef(userId)
        .orderBy('createdAt', descending: true)
        .limit(40)
        .snapshots()
        .map((snapshot) {
          return snapshot.docs
              .map((doc) => NotificationModel.fromMap(doc.data()))
              .toList();
        });
  }
}
