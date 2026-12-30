import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage_platform_interface/firebase_storage_platform_interface.dart';
import 'package:http/http.dart' as http;

/// Firebase Storage for Windows, in Dart: the same requests as the website's
/// library makes. Takes the place of Firebase's own Windows library, which
/// answers the app from the wrong thread and could close it
/// (docs/WINDOWS_PLAN.md).
///
/// Does what the app's pages need: a file's link, uploading and deleting.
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

  Future<Map<String, dynamic>> _send(http.Request request) async {
    if (await token() case final token?) {
      request.headers['authorization'] = 'Firebase $token';
    }
    final response = await http.Response.fromStream(await client.send(request));
    if (response.statusCode >= 300) {
      final code = switch (response.statusCode) {
        401 => 'unauthenticated',
        403 => 'unauthorized',
        404 => 'object-not-found',
        _ => 'unknown',
      };
      throw FirebaseException(
        plugin: 'firebase_storage',
        code: code,
        message: 'The storage server answered ${response.statusCode}.',
      );
    }
    return response.body.isEmpty
        ? const {}
        : jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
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
      _Upload(this, data, metadata?.contentType ?? 'application/octet-stream');

  Future<void> _upload(Uint8List data, String type) {
    const boundary = 'digital-munshi-file';
    final about = jsonEncode({'name': fullPath, 'contentType': type});
    final body = BytesBuilder()
      ..add(
        utf8.encode(
          '--$boundary\r\n'
          'Content-Type: application/json; charset=utf-8\r\n\r\n'
          '$about\r\n'
          '--$boundary\r\n'
          'Content-Type: $type\r\n\r\n',
        ),
      )
      ..add(data)
      ..add(utf8.encode('\r\n--$boundary--'));
    final name = Uri.encodeQueryComponent(fullPath);
    return _files._send(
      http.Request('POST', _files._url('', '?name=$name'))
        ..headers['X-Goog-Upload-Protocol'] = 'multipart'
        ..headers['content-type'] = 'multipart/related; boundary=$boundary'
        ..bodyBytes = body.takeBytes(),
    );
  }
}

class _Upload extends TaskPlatform {
  final _File _file;
  final int _size;
  late final Future<void> _sent;
  TaskState _state = TaskState.running;

  _Upload(this._file, Uint8List data, String type) : _size = data.length {
    _sent = _file
        ._upload(data, type)
        .then(
          (_) => _state = TaskState.success,
          onError: (Object e, StackTrace stack) {
            _state = TaskState.error;
            Error.throwWithStackTrace(e, stack);
          },
        );
  }

  @override
  TaskSnapshotPlatform get snapshot => _UploadSnapshot(_file, _state, _size);

  @override
  Future<TaskSnapshotPlatform> get onComplete => _sent.then((_) => snapshot);

  @override
  Stream<TaskSnapshotPlatform> get snapshotEvents => onComplete.asStream();
}

class _UploadSnapshot extends TaskSnapshotPlatform {
  @override
  final ReferencePlatform ref;

  _UploadSnapshot(this.ref, TaskState state, int size)
    : super(state, {
        'bytesTransferred': state == TaskState.success ? size : 0,
        'totalBytes': size,
      });
}
