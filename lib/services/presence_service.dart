import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Someone's last known activity, from presence/{uid}.
class Presence {
  final bool online;
  final DateTime? lastActiveAt;

  const Presence({required this.online, this.lastActiveAt});

  static const unknown = Presence(online: false);

  /// How long after the last heartbeat someone still counts as online (the
  /// app sends one every [PresenceService.heartbeat] while open, so a phone
  /// that dies or loses signal drops off within this time).
  static const freshFor = Duration(minutes: 3);

  bool isOnlineAt(DateTime now) =>
      online &&
      lastActiveAt != null &&
      now.difference(lastActiveAt!) < freshFor;

  factory Presence.fromMap(Map<String, dynamic>? map) {
    if (map == null) return unknown;
    final t = map['lastActiveAt'];
    return Presence(
      online: map['online'] == true,
      lastActiveAt: t is Timestamp ? t.toDate() : null,
    );
  }
}

/// Keeps presence/{me} current while the app is in the foreground.
class PresenceService {
  PresenceService._();
  static final instance = PresenceService._();

  static const heartbeat = Duration(seconds: 90);

  final _db = FirebaseFirestore.instance;
  Timer? _timer;

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      _db.collection('presence').doc(uid);

  void _beat(bool online) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    _doc(uid)
        .set({'online': online, 'lastActiveAt': FieldValue.serverTimestamp()})
        .catchError((_) {});
  }

  /// The app came to the foreground.
  void goOnline() {
    _beat(true);
    _timer?.cancel();
    _timer = Timer.periodic(heartbeat, (_) => _beat(true));
  }

  /// The app went to the background (or the user signs out).
  void goOffline() {
    _timer?.cancel();
    _timer = null;
    _beat(false);
  }

  Stream<Presence> watch(String uid) => _doc(
    uid,
  ).snapshots().map((s) => Presence.fromMap(s.data())).handleError((_) {});
}
