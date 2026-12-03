import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/activity_entry.dart';

/// One page of the activity log, plus where the next one starts.
class ActivityPage {
  final List<ActivityEntry> entries;
  final DocumentSnapshot<Map<String, dynamic>>? cursor;
  final bool hasMore;

  const ActivityPage(this.entries, this.cursor, {required this.hasMore});
}

/// Reads a business's activity log, newest first. Read-only: entries are
/// written by Cloud Functions. Not cached in SQLite; Firestore's own cache
/// shows what was loaded before when offline.
class ActivityService {
  static const pageSize = 30;

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  Future<ActivityPage> fetchPage(
    String businessId, {
    String? category,
    String? actorId,
    DocumentSnapshot<Map<String, dynamic>>? after,
  }) async {
    Query<Map<String, dynamic>> query = _firestore
        .collection(businessesCollection)
        .doc(businessId)
        .collection(activityCollection);
    if (category != null) query = query.where('category', isEqualTo: category);
    if (actorId != null) query = query.where('actorId', isEqualTo: actorId);
    query = query.orderBy('createdAt', descending: true).limit(pageSize);
    if (after != null) query = query.startAfterDocument(after);

    final snap = await query.get();
    return ActivityPage(
      [for (final d in snap.docs) ActivityEntry.fromMap(d.id, d.data())],
      snap.docs.isEmpty ? after : snap.docs.last,
      hasMore: snap.docs.length == pageSize,
    );
  }
}
