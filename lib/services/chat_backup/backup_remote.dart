import 'dart:io';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/googleapis_auth.dart';
import 'package:http/http.dart' as http;

/// A file kept with the backup.
typedef RemoteFile = ({String id, String name, int bytes});

/// Where backups are kept: the hidden app-data folder of the user's own
/// Google Drive (only this app can see it).
abstract class BackupRemote {
  /// Every file in the folder.
  Future<List<RemoteFile>> list();

  /// Uploads [file] as [name], or over the file [replaceId]. Returns its id.
  Future<String> upload(String name, File file, {String? replaceId});

  /// Downloads file [id] into [to].
  Future<void> download(String id, File to);

  Future<void> delete(String id);

  /// Releases the connection.
  void close() {}
}

/// [BackupRemote] on Google Drive, with an access token for the
/// drive.appdata scope.
class DriveBackupRemote extends BackupRemote {
  DriveBackupRemote(String accessToken)
    : _client = authenticatedClient(
        http.Client(),
        AccessCredentials(
          AccessToken(
            'Bearer',
            accessToken,
            // Google's tokens last an hour; the real expiry isn't given.
            DateTime.now().toUtc().add(const Duration(minutes: 50)),
          ),
          null,
          const [drive.DriveApi.driveAppdataScope],
        ),
      ) {
    _api = drive.DriveApi(_client);
  }

  static const scope = drive.DriveApi.driveAppdataScope;
  static const _folder = 'appDataFolder';

  final AuthClient _client;
  late final drive.DriveApi _api;

  @override
  Future<List<RemoteFile>> list() async {
    final out = <RemoteFile>[];
    String? page;
    do {
      final r = await _api.files.list(
        spaces: _folder,
        pageSize: 1000,
        pageToken: page,
        $fields: 'nextPageToken, files(id, name, size)',
      );
      for (final f in r.files ?? const <drive.File>[]) {
        final id = f.id;
        final name = f.name;
        if (id == null || name == null) continue;
        out.add((id: id, name: name, bytes: int.tryParse(f.size ?? '') ?? 0));
      }
      page = r.nextPageToken;
    } while (page != null);
    return out;
  }

  @override
  Future<String> upload(String name, File file, {String? replaceId}) async {
    final media = drive.Media(file.openRead(), await file.length());
    final options = drive.UploadOptions.resumable;
    final drive.File done;
    if (replaceId != null) {
      done = await _api.files.update(
        drive.File(),
        replaceId,
        uploadMedia: media,
        uploadOptions: options,
        $fields: 'id',
      );
    } else {
      done = await _api.files.create(
        drive.File()
          ..name = name
          ..parents = [_folder],
        uploadMedia: media,
        uploadOptions: options,
        $fields: 'id',
      );
    }
    return done.id!;
  }

  @override
  Future<void> download(String id, File to) async {
    final media =
        await _api.files.get(
              id,
              downloadOptions: drive.DownloadOptions.fullMedia,
            )
            as drive.Media;
    final sink = to.openWrite();
    try {
      await media.stream.pipe(sink);
    } finally {
      await sink.close().catchError((_) {});
    }
  }

  @override
  Future<void> delete(String id) => _api.files.delete(id);

  @override
  void close() => _client.close();
}
