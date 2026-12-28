import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/services/storage_service.dart';

/// The link to someone's photo in Storage; null without one.
final storedPhotoProvider = FutureProvider.family<String?, String>(
  (ref, uid) => StorageService().profilePicUrl(uid),
);

/// The signed-in person's photo; null without one. Kept apart from their
/// profile, because a change to that downloads the businesses again.
final myPhotoProvider = Provider<String?>((ref) {
  final user = ref.watch(currentUserProvider).value;
  if (user == null) return null;
  final stored = ref.watch(storedPhotoProvider(user.uid));
  if (!stored.isLoading && stored.value != null) return stored.value;
  final saved = user.profilePic ?? '';
  // A path to a file on a phone means nothing here.
  return saved.startsWith('http') ? saved : null;
});
