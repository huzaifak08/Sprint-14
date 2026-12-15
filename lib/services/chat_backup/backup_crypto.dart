import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

/// End-to-end encryption for chat backups.
///
/// Each backup has one random 256-bit key (the data key). Everything put on
/// Drive is encrypted with it (AES-256-GCM). The data key itself is stored
/// on Drive only wrapped (encrypted) by a key made from the user's backup
/// password (Argon2id) or 64-digit recovery key (HKDF), so neither Google
/// nor we can read a backup.
abstract final class BackupCrypto {
  static final _aes = AesGcm.with256bits();
  static const _nonceLength = 12;
  static const _macLength = 16;
  static const _magic = [0x44, 0x4D, 0x42, 0x31]; // "DMB1"

  /// Plaintext bytes per encrypted chunk of a file.
  static const chunkSize = 1024 * 1024;

  /// Password hashing cost (OWASP's minimum for Argon2id).
  static const argonMemoryKiB = 19 * 1024;
  static const argonIterations = 2;

  static final _random = Random.secure();

  static Uint8List randomBytes(int n) =>
      Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

  /// A new data key.
  static Uint8List newDataKey() => randomBytes(32);

  /// A new 64-digit recovery key.
  static String newRecoveryKey() =>
      List.generate(64, (_) => _random.nextInt(10)).join();

  /// The digits of a typed recovery key (spaces and dashes ignored), or
  /// null if it isn't 64 digits.
  static String? normalizeRecoveryKey(String typed) {
    final digits = typed.replaceAll(RegExp(r'[\s-]'), '');
    return RegExp(r'^\d{64}$').hasMatch(digits) ? digits : null;
  }

  /// "1234 5678 …": a recovery key in groups of four, to write down.
  static String formatRecoveryKey(String digits) => [
    for (var i = 0; i < digits.length; i += 4)
      digits.substring(i, min(i + 4, digits.length)),
  ].join(' ');

  /// The key that wraps the data key, from [secret] (a password, or a
  /// recovery key's digits) and the backup's [kdf] settings. A password
  /// is hashed on another isolate (it takes a moment).
  static Future<Uint8List> wrappingKey(String secret, BackupKdf kdf) async {
    if (kdf.kind == BackupKdf.recoveryKey) {
      final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(utf8.encode(secret)),
        nonce: kdf.salt,
        info: utf8.encode('digital-munshi chat backup key'),
      );
      return Uint8List.fromList(await key.extractBytes());
    }
    final memory = kdf.memoryKiB;
    final iterations = kdf.iterations;
    final salt = kdf.salt;
    return Isolate.run(() async {
      final key = await Argon2id(
        parallelism: 1,
        memory: memory,
        iterations: iterations,
        hashLength: 32,
      ).deriveKey(secretKey: SecretKey(utf8.encode(secret)), nonce: salt);
      return Uint8List.fromList(await key.extractBytes());
    });
  }

  /// Encrypts [clear] with [key]: nonce, ciphertext and tag together.
  static Future<Uint8List> seal(
    List<int> clear,
    List<int> key, {
    required String aad,
  }) async {
    final box = await _aes.encrypt(
      clear,
      secretKey: SecretKey(key),
      nonce: randomBytes(_nonceLength),
      aad: utf8.encode(aad),
    );
    return box.concatenation();
  }

  /// Opens what [seal] made. Throws [BackupKeyError] if the key is wrong
  /// or the data was changed.
  static Future<Uint8List> open(
    List<int> sealed,
    List<int> key, {
    required String aad,
  }) async {
    try {
      final box = SecretBox.fromConcatenation(
        sealed,
        nonceLength: _nonceLength,
        macLength: _macLength,
      );
      final clear = await _aes.decrypt(
        box,
        secretKey: SecretKey(key),
        aad: utf8.encode(aad),
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const BackupKeyError();
    } on ArgumentError {
      throw const BackupKeyError();
    }
  }

  static List<int> _chunkAad(String tag, int index, bool last) => [
    ...utf8.encode('$tag:'),
    ...(ByteData(8)..setUint64(0, index)).buffer.asUint8List(),
    last ? 1 : 0,
  ];

  /// Encrypts the file at [from] into [to] in chunks, each sealed with its
  /// place and whether it's the last, so a backup file can't be cut short
  /// or reordered. [tag] names the file (its Drive name).
  static Future<void> encryptFile(
    File from,
    File to,
    List<int> key, {
    required String tag,
    int chunk = chunkSize,
  }) async {
    final length = await from.length();
    final count = length ~/ chunk + 1; // the last may be empty
    final input = await from.open();
    final out = to.openWrite();
    try {
      out.add([
        ..._magic,
        ...(ByteData(4)..setUint32(0, chunk)).buffer.asUint8List(),
      ]);
      for (var i = 0; i < count; i++) {
        final clear = await input.read(min(chunk, length - i * chunk));
        final box = await _aes.encrypt(
          clear,
          secretKey: SecretKey(key),
          nonce: randomBytes(_nonceLength),
          aad: _chunkAad(tag, i, i == count - 1),
        );
        out.add(box.concatenation());
      }
    } finally {
      await input.close();
      await out.close();
    }
  }

  /// Decrypts what [encryptFile] made. Throws [BackupKeyError] if the key
  /// is wrong or the file was changed, cut short or isn't a backup file.
  static Future<void> decryptFile(
    File from,
    File to,
    List<int> key, {
    required String tag,
  }) async {
    final length = await from.length();
    final input = await from.open();
    final out = to.openWrite();
    try {
      final header = await input.read(8);
      if (header.length < 8 ||
          !List.generate(4, (i) => header[i] == _magic[i]).every((x) => x)) {
        throw const BackupKeyError();
      }
      final chunk = ByteData.sublistView(header, 4).getUint32(0);
      final sealedChunk = chunk + _nonceLength + _macLength;
      var at = 8;
      var i = 0;
      var sawLast = false;
      while (at < length) {
        final take = min(sealedChunk, length - at);
        final sealed = await input.read(take);
        at += take;
        final last = at >= length;
        try {
          final box = SecretBox.fromConcatenation(
            sealed,
            nonceLength: _nonceLength,
            macLength: _macLength,
          );
          out.add(
            await _aes.decrypt(
              box,
              secretKey: SecretKey(key),
              aad: _chunkAad(tag, i, last),
            ),
          );
        } on SecretBoxAuthenticationError {
          throw const BackupKeyError();
        } on ArgumentError {
          throw const BackupKeyError();
        }
        sawLast = last;
        i++;
      }
      if (!sawLast) throw const BackupKeyError();
    } finally {
      await input.close();
      await out.close();
    }
  }
}

/// The password or key doesn't open this backup (or it was changed).
class BackupKeyError implements Exception {
  const BackupKeyError();

  @override
  String toString() => 'BackupKeyError';
}

/// How a backup's wrapping key is made from what the user knows.
class BackupKdf {
  static const password = 'argon2id';
  static const recoveryKey = 'hkdf';

  final String kind;
  final Uint8List salt;
  final int memoryKiB;
  final int iterations;

  const BackupKdf({
    required this.kind,
    required this.salt,
    this.memoryKiB = BackupCrypto.argonMemoryKiB,
    this.iterations = BackupCrypto.argonIterations,
  });

  /// New settings for a password, or for a recovery key.
  factory BackupKdf.forPassword({int? memoryKiB, int? iterations}) => BackupKdf(
    kind: password,
    salt: BackupCrypto.randomBytes(16),
    memoryKiB: memoryKiB ?? BackupCrypto.argonMemoryKiB,
    iterations: iterations ?? BackupCrypto.argonIterations,
  );

  factory BackupKdf.forRecoveryKey() =>
      BackupKdf(kind: recoveryKey, salt: BackupCrypto.randomBytes(16));

  bool get isPassword => kind == password;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'salt': base64Encode(salt),
    if (isPassword) 'memoryKiB': memoryKiB,
    if (isPassword) 'iterations': iterations,
  };

  factory BackupKdf.fromJson(Map<String, dynamic> j) => BackupKdf(
    kind: j['kind'] as String,
    salt: base64Decode(j['salt'] as String),
    memoryKiB: (j['memoryKiB'] as num?)?.toInt() ?? BackupCrypto.argonMemoryKiB,
    iterations:
        (j['iterations'] as num?)?.toInt() ?? BackupCrypto.argonIterations,
  );
}
