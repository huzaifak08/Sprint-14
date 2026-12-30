import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi_windows/sync/upload_watcher.dart';

void main() {
  late bool online;
  late bool waiting;
  late int uploads;
  late Future<void> Function() upload;
  late StreamController<void> connection;

  setUp(() {
    online = true;
    waiting = false;
    uploads = 0;
    upload = () async => uploads++;
    connection = StreamController<void>.broadcast(sync: true);
  });

  void run(void Function(FakeAsync time, UploadWatcher watcher) body) =>
      fakeAsync((time) {
        final watcher = UploadWatcher(
          upload: () => upload(),
          isOnline: () async => online,
          hasWaiting: () async => waiting,
          connectionChanges: connection.stream,
        );
        time.flushMicrotasks();
        body(time, watcher);
        watcher.dispose();
      });

  test('uploads nothing while everything is saved', () {
    run((time, watcher) {
      time.elapse(const Duration(minutes: 1));
      expect(uploads, 0);
      expect(watcher.value, const UploadStatus(online: true, waiting: false));
    });
  });

  test('waits offline, and uploads as soon as the connection is back', () {
    online = false;
    waiting = true;
    run((time, watcher) {
      time.elapse(const Duration(minutes: 1));
      expect(uploads, 0);
      expect(watcher.value, const UploadStatus(online: false, waiting: true));

      online = true;
      upload = () async {
        uploads++;
        waiting = false;
      };
      connection.add(null);
      time.elapse(const Duration(seconds: 2));
      expect(uploads, 1);
      expect(watcher.value, const UploadStatus(online: true, waiting: false));
    });
  });

  test('tries a failed upload again, but not all the time', () {
    waiting = true;
    upload = () async {
      uploads++;
      throw StateError('no answer');
    };
    run((time, watcher) {
      expect(uploads, 1);
      time.elapse(const Duration(seconds: 18));
      expect(uploads, 1);
      time.elapse(const Duration(seconds: 6));
      expect(uploads, 2);
    });
  });

  test('never runs two uploads at once', () {
    waiting = true;
    late Completer<void> slow;
    upload = () {
      uploads++;
      slow = Completer(); // of the test's own clock
      return slow.future;
    };
    run((time, watcher) {
      time.elapse(const Duration(seconds: 50));
      expect(uploads, 1);
      slow.complete();
      time.elapse(const Duration(seconds: 2));
      expect(uploads, 2);
    });
  });
}
