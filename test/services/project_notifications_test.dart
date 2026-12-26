import 'package:digital_munshi/services/project_notifications.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('payload names the project; other payloads are not projects', () {
    expect(ProjectNotifications.projectOf('project:abc'), 'abc');
    expect(ProjectNotifications.projectOf('project:'), isNull);
    expect(ProjectNotifications.projectOf('chat:a_b|m'), isNull);
    expect(ProjectNotifications.projectOf(null), isNull);
  });

  test('ids are stable and apart from chat ids', () {
    final id = ProjectNotifications.idFor('project_a_project.applyForProduction');
    expect(id, ProjectNotifications.idFor('project_a_project.applyForProduction'));
    expect(id & 0x40000000, 0); // chat ids set this bit
    expect(id & 0x20000000, isNot(0));
  });

  test('only the project button is handled', () async {
    final tap = NotificationResponse(
      notificationResponseType: NotificationResponseType.selectedNotification,
      payload: 'project:abc',
    );
    expect(await ProjectNotifications.handleAction(tap), isFalse);
    final chat = NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      actionId: ProjectNotifications.actionApplied,
      payload: 'chat:a_b|',
    );
    expect(await ProjectNotifications.handleAction(chat), isFalse);
  });
}
