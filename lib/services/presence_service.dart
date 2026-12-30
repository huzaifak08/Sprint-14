import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:digital_munshi/helpers/app_platform.dart';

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
    if (!isPhoneApp) return; // the phone may still be online
    _timer?.cancel();
    _timer = null;
    _beat(false);
  }

  /// [uid]'s presence, live. Also sends an offline copy when their last
  /// heartbeat goes stale: a phone that dies never writes "offline", and
  /// without a new value the green dot would stay on.
  Stream<Presence> watch(String uid) {
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? sub;
    Timer? stale;
    late final StreamController<Presence> out;

    void emit(Presence p) {
      stale?.cancel();
      out.add(p);
      final at = p.lastActiveAt;
      if (!p.online || at == null) return;
      final left = at.add(Presence.freshFor).difference(DateTime.now());
      if (left.isNegative) return; // already shown as offline
      stale = Timer(left + const Duration(seconds: 1), () {
        out.add(Presence(online: false, lastActiveAt: at));
      });
    }

    out = StreamController<Presence>(
      onListen: () {
        sub = _doc(uid).snapshots().listen(
          (s) => emit(Presence.fromMap(s.data())),
          onError: (_) {}, // e.g. no chat with them: no presence shown
        );
      },
      onCancel: () async {
        stale?.cancel();
        await sub?.cancel();
      },
    );
    return out.stream;
  }
}
