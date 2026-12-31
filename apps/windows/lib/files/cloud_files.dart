import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage_platform_interface/firebase_storage_platform_interface.dart';
import 'package:http/http.dart' as http;

/// Firebase Storage for Windows, in Dart: the same requests as the website's
/// library makes. Takes the place of Firebase's own Windows library, which
/// answers the app from the wrong thread and could close it
/// (docs/WINDOWS_PLAN.md).
///
/// Does what the app's pages need: a file's link, uploading, downloading and
/// deleting.
class CloudFiles extends FirebaseStoragePlatform {
  /// The signed-in user's token; null while signed out.
  final Future<String?> Function() token;
  final http.Client client;

  /// Shared with the ones made for a bucket.
  final _Server _server;

  CloudFiles({required this.token, http.Client? client})
    : client = client ?? http.Client(),
      _server = _Server(),
      super(bucket: '');

  CloudFiles._of(CloudFiles all, FirebaseApp app, String bucket)
    : token = all.token,
      client = all.client,
      _server = all._server,
      super(appInstance: app, bucket: bucket);

  /// Makes `FirebaseStorage.instance` use this.
  void use() => FirebaseStoragePlatform.instance = this;

  @override
  FirebaseStoragePlatform delegateFor({
    required FirebaseApp app,
    required String bucket,
  }) => CloudFiles._of(this, app, bucket);

  @override
  Future<void> useStorageEmulator(String host, int port) async =>
      _server.address = 'http://$host:$port';

  @override
  ReferencePlatform ref(String path) => _File(this, path);

  Uri _url(String path, [String query = '']) => Uri.parse(
    '${_server.address}/v0/b/$bucket/o'
    '${path.isEmpty ? '' : '/${Uri.encodeComponent(path)}'}$query',
  );

  /// The server's answer; throws its refusal as Firebase's own does.
  Future<http.StreamedResponse> _ask(http.BaseRequest request) async {
    if (await token() case final token?) {
      request.headers['authorization'] = 'Firebase $token';
    }
    final response = await client.send(request);
    if (response.statusCode < 300) return response;
    response.stream.drain<void>().ignore();
    throw FirebaseException(
      plugin: 'firebase_storage',
      code: switch (response.statusCode) {
        401 => 'unauthenticated',
        403 => 'unauthorized',
        404 => 'object-not-found',
        _ => 'unknown',
      },
      message: 'The storage server answered ${response.statusCode}.',
    );
  }

  Future<Map<String, dynamic>> _send(http.BaseRequest request) async {
    final answer = await http.Response.fromStream(await _ask(request));
    return answer.body.isEmpty
        ? const {}
        : jsonDecode(utf8.decode(answer.bodyBytes)) as Map<String, dynamic>;
  }
}

class _Server {
  String address = 'https://firebasestorage.googleapis.com';
}

class _File extends ReferencePlatform {
  final CloudFiles _files;
  _File(this._files, String path) : super(_files, path);

  @override
  Future<String> getDownloadURL() async {
    final about = await _files._send(
      http.Request('GET', _files._url(fullPath)),
    );
    final tokens = about['downloadTokens'];
    if (tokens is! String || tokens.isEmpty) {
      throw FirebaseException(
        plugin: 'firebase_storage',
        code: 'no-download-url',
        message: 'The file has no link.',
      );
    }
    final token = Uri.encodeQueryComponent(tokens.split(',').first);
    return _files._url(fullPath, '?alt=media&token=$token').toString();
  }

  @override
  Future<void> delete() =>
      _files._send(http.Request('DELETE', _files._url(fullPath)));

  @override
  TaskPlatform putData(Uint8List data, [SettableMetadata? metadata]) =>
      _upload(() => Stream.value(data), data.length, metadata);

  @override
  TaskPlatform putFile(File file, [SettableMetadata? metadata]) =>
      _upload(file.openRead, file.lengthSync(), metadata);

  TaskPlatform _upload(
    Stream<List<int>> Function() data,
    int size,
    SettableMetadata? metadata,
  ) => _Transfer(this, size, (task) async {
    const boundary = 'digital-munshi-file';
    final type = metadata?.contentType ?? 'application/octet-stream';
    final about = jsonEncode({
      'name': fullPath,
      'contentType': type,
      'cacheControl': ?metadata?.cacheControl,
    });
    final before = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=utf-8\r\n\r\n'
      '$about\r\n'
      '--$boundary\r\n'
      'Content-Type: $type\r\n\r\n',
    );
    final after = utf8.encode('\r\n--$boundary--');
    final name = Uri.encodeQueryComponent(fullPath);
    final request =
        http.AbortableStreamedRequest(
            'POST',
            _files._url('', '?name=$name'),
            abortTrigger: task.cancelled,
          )
          ..headers['X-Goog-Upload-Protocol'] = 'multipart'
          ..headers['content-type'] = 'multipart/related; boundary=$boundary'
          ..contentLength = before.length + size + after.length;
    // Read as fast as it is sent, so a video is never in memory whole.
    request.sink
        .addStream(() async* {
          yield before;
          await for (final part in data()) {
            // In small parts, so there is progress to show.
            for (var i = 0; i < part.length; i += _part) {
              final end = min(i + _part, part.length);
              yield part.sublist(i, end);
              task.moved(end - i);
            }
          }
          yield after;
        }())
        .whenComplete(request.sink.close)
        .ignore();
    await _files._send(request);
  });

  static const _part = 64 * 1024;

  @override
  TaskPlatform writeToFile(File file) => _Transfer(this, 0, (task) async {
    final answer = await _files._ask(
      http.AbortableRequest(
        'GET',
        _files._url(fullPath, '?alt=media'),
        abortTrigger: task.cancelled,
      ),
    );
    task.size = answer.contentLength ?? 0;
    final to = file.openWrite();
    try {
      await to.addStream(
        // Never hangs on a connection that died.
        answer.stream.timeout(const Duration(minutes: 1)).map((part) {
          task.moved(part.length);
          return part;
        }),
      );
    } finally {
      await to.close();
    }
  });
}

/// An upload or a download that is under way.
class _Transfer extends TaskPlatform {
  final ReferencePlatform _file;
  final _events = StreamController<TaskSnapshotPlatform>.broadcast();
  final _cancel = Completer<void>();
  late final Future<void> _done;
  TaskState _state = TaskState.running;

  /// In bytes; 0 while it isn't known.
  int size;
  int _moved = 0;

  _Transfer(this._file, this.size, Future<void> Function(_Transfer) run) {
    _done = _run(run)..ignore(); // whoever waits for it hears of a failure
  }

  Future<void> _run(Future<void> Function(_Transfer) run) async {
    try {
      await run(this);
      _state = TaskState.success;
    } on http.RequestAbortedException {
      _state = TaskState.canceled;
      throw FirebaseException(
        plugin: 'firebase_storage',
        code: 'canceled',
        message: 'Stopped.',
      );
    } catch (_) {
      _state = TaskState.error;
      rethrow;
    } finally {
      if (_state == TaskState.success) _events.add(snapshot);
      _events.close().ignore();
    }
  }

  /// Completes when it should stop.
  Future<void> get cancelled => _cancel.future;

  /// [bytes] more are across.
  void moved(int bytes) {
    _moved += bytes;
    if (!_events.isClosed) _events.add(snapshot);
  }

  @override
  Future<bool> cancel() async {
    if (_state != TaskState.running || _cancel.isCompleted) return false;
    _cancel.complete();
    return true;
  }

  @override
  TaskSnapshotPlatform get snapshot =>
      _TransferSnapshot(_file, _state, _moved, size);

  @override
  Future<TaskSnapshotPlatform> get onComplete => _done.then((_) => snapshot);

  @override
  Stream<TaskSnapshotPlatform> get snapshotEvents => _events.stream;
}

class _TransferSnapshot extends TaskSnapshotPlatform {
  @override
  final ReferencePlatform ref;

  _TransferSnapshot(this.ref, TaskState state, int moved, int size)
    : super(state, {'bytesTransferred': moved, 'totalBytes': size});
}
