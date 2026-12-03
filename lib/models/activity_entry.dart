import 'package:cloud_firestore/cloud_firestore.dart';

/// One line of a business's activity log
/// (businesses/{id}/activity/{entryId}), written only by Cloud Functions.
///
/// [summary] says what happened ("recorded a sale of PKR 1,200 — Shirt");
/// the screen puts [actorName] in front of it. The name is a snapshot, so
/// entries by people who have since left still read correctly.
class ActivityEntry {
  final String id;

  /// What happened, e.g. 'sale.created'.
  final String type;

  /// One of [ActivityCategory].
  final String category;
  final String summary;
  final String actorId;
  final String actorName;

  /// Id of the sale, product, member… it is about.
  final String targetId;
  final DateTime createdAt;

  const ActivityEntry({
    required this.id,
    required this.type,
    required this.category,
    required this.summary,
    required this.actorId,
    required this.actorName,
    required this.targetId,
    required this.createdAt,
  });

  factory ActivityEntry.fromMap(String id, Map<String, dynamic> map) {
    final at = map['createdAt'];
    return ActivityEntry(
      id: id,
      type: map['type']?.toString() ?? '',
      category: map['category']?.toString() ?? ActivityCategory.business,
      summary: map['summary']?.toString() ?? '',
      actorId: map['actorId']?.toString() ?? '',
      actorName: map['actorName']?.toString() ?? '',
      targetId: map['targetId']?.toString() ?? '',
      createdAt: at is Timestamp ? at.toDate() : DateTime.now(),
    );
  }
}

/// Filters on the log, matching `categoryOf` in functions/src/activity.js.
abstract final class ActivityCategory {
  static const sales = 'sales';
  static const expenses = 'expenses';
  static const products = 'products';
  static const team = 'team';
  static const business = 'business';

  static const all = [sales, expenses, products, team, business];
}
