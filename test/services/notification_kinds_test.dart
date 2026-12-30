import 'package:digital_munshi/notifications/notification_kinds.dart';
import 'package:digital_munshi/services/project_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release reminders have their own look and open their project', () {
    for (final type in ['project.secondRelease', 'project.thirdRelease']) {
      expect(NotificationKind.of(type).type, type);
      expect(type, startsWith(ProjectNotifications.typePrefix));
    }
    // A version that doesn't know a kind (the published website) shows a bell.
    expect(NotificationKind.of('project.new'), NotificationKind.fallback);
  });
}
