/// Thrown by a notifier when the user tries an action their access doesn't
/// allow. Screens hide such actions already; this is the second line of
/// defence so a screen bug can't write anything (the Firestore rules are
/// the last one).
class PermissionDenied implements Exception {
  final String action;
  const PermissionDenied(this.action);

  @override
  String toString() => "You don't have permission to $action.";
}

/// Throws [PermissionDenied] for [action] unless [allowed].
void ensureAllowed(bool allowed, String action) {
  if (!allowed) throw PermissionDenied(action);
}
