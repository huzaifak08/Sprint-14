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

/// An access token for the drive.appdata scope. [stale]: one Google just
/// refused (expired or revoked), to be replaced rather than given again.
typedef DriveTokenSource = Future<String> Function({String? stale});

/// [BackupRemote] on Google Drive. Tokens last about an hour, and a long
/// backup outlives one: a new token is asked for every half hour, and once
/// more whenever Google refuses the one in use.
class DriveBackupRemote extends BackupRemote {
  DriveBackupRemote(this._tokens, {http.Client? client})
    : _http = client ?? http.Client();

  static const scope = drive.DriveApi.driveAppdataScope;
  static const _folder = 'appDataFolder';
  static const _renewAfter = Duration(minutes: 30);

  final DriveTokenSource _tokens;
  final http.Client _http;
  String? _token;
  DateTime _tokenAt = DateTime(2000);
  drive.DriveApi? _api;

  /// Google refused the token (expired or access withdrawn).
  static bool isAuthRefusal(Object e) =>
      e is AccessDeniedException ||
      (e is drive.DetailedApiRequestError && e.status == 401);

  Future<drive.DriveApi> _drive({String? stale}) async {
    final api = _api;
    if (api != null &&
        stale == null &&
        DateTime.now().difference(_tokenAt) < _renewAfter) {
      return api;
    }
    final token = await _tokens(stale: stale);
    _token = token;
    _tokenAt = DateTime.now();
    // Wraps the one HTTP client, which [close] releases.
    return _api = drive.DriveApi(
      authenticatedClient(
        _http,
        AccessCredentials(
          // The real expiry isn't given; a refusal is handled in [_call].
          AccessToken(
            'Bearer',
            token,
            DateTime.now().toUtc().add(const Duration(minutes: 50)),
          ),
          null,
          const [scope],
        ),
      ),
    );
  }

  /// Runs [call], once more with a new token if Google refused this one.
  Future<T> _call<T>(Future<T> Function(drive.DriveApi api) call) async {
    try {
      return await call(await _drive());
    } catch (e) {
      if (!isAuthRefusal(e)) rethrow;
      return call(await _drive(stale: _token));
    }
  }

  @override
  Future<List<RemoteFile>> list() async {
    final out = <RemoteFile>[];
    String? page;
    do {
      final pageToken = page;
      final r = await _call(
        (api) => api.files.list(
          spaces: _folder,
          pageSize: 1000,
          pageToken: pageToken,
          $fields: 'nextPageToken, files(id, name, size)',
        ),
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
    final length = await file.length();
    final options = drive.UploadOptions.resumable;
    // The file is read afresh on each try.
    final done = await _call((api) {
      final media = drive.Media(file.openRead(), length);
      if (replaceId != null) {
        return api.files.update(
          drive.File(),
          replaceId,
          uploadMedia: media,
          uploadOptions: options,
          $fields: 'id',
        );
      }
      return api.files.create(
        drive.File()
          ..name = name
          ..parents = [_folder],
        uploadMedia: media,
        uploadOptions: options,
        $fields: 'id',
      );
    });
    return done.id!;
  }

  @override
  Future<void> download(String id, File to) => _call((api) async {
    final media =
        await api.files.get(
              id,
              downloadOptions: drive.DownloadOptions.fullMedia,
            )
            as drive.Media;
    final sink = to.openWrite(); // starts the file over on a second try
    try {
      await media.stream.pipe(sink);
    } finally {
      await sink.close().catchError((_) {});
    }
  });

  @override
  Future<void> delete(String id) => _call((api) => api.files.delete(id));

  @override
  void close() => _http.close();
}
