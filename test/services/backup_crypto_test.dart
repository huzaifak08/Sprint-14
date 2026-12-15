import 'dart:io';
import 'dart:typed_data';
import 'package:digital_munshi/services/chat_backup/backup_crypto.dart';
import 'package:digital_munshi/services/chat_backup/backup_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup_crypto_test');
  });

  tearDown(() => dir.delete(recursive: true));

  test('recovery keys: 64 digits, typed with spaces or dashes', () {
    final key = BackupCrypto.newRecoveryKey();
    expect(key, matches(RegExp(r'^\d{64}$')));
    final shown = BackupCrypto.formatRecoveryKey(key);
    expect(shown.split(' '), hasLength(16));
    expect(BackupCrypto.normalizeRecoveryKey(shown), key);
    expect(BackupCrypto.normalizeRecoveryKey(shown.replaceAll(' ', '-')), key);
    expect(BackupCrypto.normalizeRecoveryKey('123'), isNull);
    expect(BackupCrypto.normalizeRecoveryKey('${key.substring(1)}x'), isNull);
  });

  test('sealed data opens only with its key and label', () async {
    final key = BackupCrypto.newDataKey();
    final sealed = await BackupCrypto.seal([1, 2, 3], key, aad: 'a');
    expect(await BackupCrypto.open(sealed, key, aad: 'a'), [1, 2, 3]);
    expect(
      BackupCrypto.open(sealed, BackupCrypto.newDataKey(), aad: 'a'),
      throwsA(isA<BackupKeyError>()),
    );
    expect(
      BackupCrypto.open(sealed, key, aad: 'b'),
      throwsA(isA<BackupKeyError>()),
    );
  });

  test('the data key unwraps only with the right password or key', () async {
    final dataKey = BackupCrypto.newDataKey();
    // A cheap Argon2id for the test; the app uses the real cost.
    final byPassword = await BackupHeader.create(
      uid: 'a',
      dataKey: dataKey,
      secret: 'correct horse',
      kdf: BackupKdf.forPassword(memoryKiB: 64, iterations: 1),
    );
    expect(await byPassword.unwrap('a', 'correct horse'), dataKey);
    expect(
      byPassword.unwrap('a', 'wrong horse'),
      throwsA(isA<BackupKeyError>()),
    );
    // Another account's backup can't be passed off as this one's.
    expect(
      byPassword.unwrap('b', 'correct horse'),
      throwsA(isA<BackupKeyError>()),
    );
    // Survives the trip through the manifest.
    final again = BackupHeader.fromJson(byPassword.toJson());
    expect(again.kdf.memoryKiB, 64);
    expect(await again.unwrap('a', 'correct horse'), dataKey);

    final digits = BackupCrypto.newRecoveryKey();
    final byKey = await BackupHeader.create(
      uid: 'a',
      dataKey: dataKey,
      secret: digits,
      kdf: BackupKdf.forRecoveryKey(),
    );
    expect(byKey.kdf.isPassword, isFalse);
    expect(await byKey.unwrap('a', digits), dataKey);
    expect(
      byKey.unwrap('a', BackupCrypto.newRecoveryKey()),
      throwsA(isA<BackupKeyError>()),
    );
  });

  group('files', () {
    final key = BackupCrypto.newDataKey();

    Future<List<int>> roundTrip(List<int> bytes, {int chunk = 16}) async {
      final plain = File('${dir.path}/p')..writeAsBytesSync(bytes);
      final sealed = File('${dir.path}/s');
      final back = File('${dir.path}/b');
      await BackupCrypto.encryptFile(
        plain,
        sealed,
        key,
        tag: 'f',
        chunk: chunk,
      );
      await BackupCrypto.decryptFile(sealed, back, key, tag: 'f');
      return back.readAsBytes();
    }

    test('round trip, whatever the length', () async {
      for (final n in [0, 1, 15, 16, 17, 32, 100]) {
        final bytes = List.generate(n, (i) => i % 256);
        expect(await roundTrip(bytes), bytes, reason: '$n bytes');
      }
    });

    Future<File> sealedOf(int n) async {
      final plain = File('${dir.path}/p')
        ..writeAsBytesSync(List.generate(n, (i) => i % 256));
      final sealed = File('${dir.path}/s');
      await BackupCrypto.encryptFile(plain, sealed, key, tag: 'f', chunk: 16);
      return sealed;
    }

    Future<void> expectRefused(File sealed, {String tag = 'f'}) => expectLater(
      BackupCrypto.decryptFile(sealed, File('${dir.path}/x'), key, tag: tag),
      throwsA(isA<BackupKeyError>()),
    );

    test('a changed, cut short or renamed file is refused', () async {
      final changed = await sealedOf(40);
      final bytes = changed.readAsBytesSync();
      bytes[20] ^= 1;
      changed.writeAsBytesSync(bytes);
      await expectRefused(changed);

      // Cut at a chunk boundary: the last chunk is missing.
      final cut = await sealedOf(40);
      final whole = cut.readAsBytesSync();
      const sealedChunk = 16 + 12 + 16;
      cut.writeAsBytesSync(
        Uint8List.sublistView(whole, 0, 8 + 2 * sealedChunk),
      );
      await expectRefused(cut);

      // Moved to another name on Drive.
      await expectRefused(await sealedOf(40), tag: 'g');

      // Not a backup file at all.
      final junk = File('${dir.path}/j')..writeAsBytesSync([1, 2, 3]);
      await expectRefused(junk);
    });
  });
}
