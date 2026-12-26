import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/services/backup_service.dart';

/// Encrypted backup envelope magic header (8 bytes ASCII).
final List<int> _kEnvelopeMagic = utf8.encode('MHIBKP01');

/// Argon2id + AES-256-GCM (AEAD) encrypted backup wrapper (PRD v1.3 §6.3).
///
/// Envelope layout:
/// `[8B magic 'MHIBKP01'][4B BE header length][UTF-8 JSON header]`
/// `[ciphertext][16B AES-GCM MAC]`
///
/// The UTF-8 JSON header bytes are passed as AAD so tampering with KDF
/// parameters, salt, or nonce fails AEAD verification immediately.
/// The backup password is **never** written into the envelope or logs.
final class EncryptedBackupService {
  const EncryptedBackupService({
    this.backupService = const BackupService(),
    this.argon2MemoryKiB = 19456,
    this.argon2Iterations = 2,
    this.argon2Parallelism = 1,
  });

  final BackupService backupService;
  final int argon2MemoryKiB;
  final int argon2Iterations;
  final int argon2Parallelism;

  static const int _kSaltLength = 16;
  static const int _kNonceLength = 12;
  static const int _kMacLength = 16;
  static const int _kKeyLength = 32;

  /// Creates a backup ZIP in a temporary directory, encrypts it with
  /// Argon2id + AES-256-GCM, and atomically writes [outputFile].
  Future<BackupResult> createEncryptedBackup({
    required AppDatabase database,
    required Directory mediaDir,
    required File outputFile,
    required String password,
  }) async {
    _requirePassword(password);
    await outputFile.parent.create(recursive: true);
    final workDir = await outputFile.parent.createTemp('mhi_enc_bkp_');
    final tempZip = File(p.join(workDir.path, 'plain.zip'));
    final tempOut = File('${outputFile.path}.tmp');

    try {
      final result = await backupService.createBackup(
        database: database,
        mediaDir: mediaDir,
        outputZipFile: tempZip,
      );
      final plainBytes = await tempZip.readAsBytes();
      final envelopeBytes = await encryptBytes(plainBytes, password: password);
      await tempOut.writeAsBytes(envelopeBytes, flush: true);
      await _replaceFile(tempOut, outputFile);
      return BackupResult(
        zipFile: outputFile,
        manifest: result.manifest,
        fileCount: result.fileCount,
        unencryptedWarning:
            '已使用 Argon2id + AES-256-GCM 加密。請妥善保管備份密碼，遺失密碼將無法復原。',
      );
    } finally {
      if (await tempOut.exists()) {
        await tempOut.delete();
      }
      if (await workDir.exists()) {
        await workDir.delete(recursive: true);
      }
    }
  }

  /// Decrypts [encryptedFile] and passes the verified ZIP to
  /// [BackupService.restoreBackup]. Any decryption, SHA-256, or SQLite
  /// integrity failure throws [BackupVerificationException] without touching
  /// live data (TC-BKP-04).
  Future<RestoreResult> restoreEncryptedBackup({
    required File encryptedFile,
    required String password,
    required File targetDatabaseFile,
    required Directory targetMediaDir,
    Future<void> Function()? closeActiveDatabase,
  }) async {
    _requirePassword(password);
    if (!await encryptedFile.exists()) {
      throw const BackupVerificationException('找不到加密備份檔案');
    }
    final envelopeBytes = await encryptedFile.readAsBytes();
    final plainBytes = await decryptBytes(envelopeBytes, password: password);

    await targetDatabaseFile.parent.create(recursive: true);
    final workDir = await targetDatabaseFile.parent.createTemp('mhi_dec_rst_');
    final tempZip = File(p.join(workDir.path, 'decrypted.zip'));
    try {
      await tempZip.writeAsBytes(plainBytes, flush: true);
      return await backupService.restoreBackup(
        zipFile: tempZip,
        targetDatabaseFile: targetDatabaseFile,
        targetMediaDir: targetMediaDir,
        closeActiveDatabase: closeActiveDatabase,
      );
    } finally {
      if (await workDir.exists()) {
        await workDir.delete(recursive: true);
      }
    }
  }

  /// Encrypts raw bytes into the versioned AEAD envelope.
  Future<Uint8List> encryptBytes(
    List<int> plaintext, {
    required String password,
  }) async {
    _requirePassword(password);
    final random = Random.secure();
    final salt = List<int>.generate(_kSaltLength, (_) => random.nextInt(256));
    final nonce = List<int>.generate(_kNonceLength, (_) => random.nextInt(256));

    final headerJson = <String, Object?>{
      'kdf': 'argon2id',
      'memory': argon2MemoryKiB,
      'iterations': argon2Iterations,
      'parallelism': argon2Parallelism,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'cipher': 'aes-256-gcm',
    };
    final headerBytes = utf8.encode(jsonEncode(headerJson));

    final key = await _deriveKey(
      password: password,
      salt: salt,
      memoryKiB: argon2MemoryKiB,
      iterations: argon2Iterations,
      parallelism: argon2Parallelism,
    );
    final cipher = AesGcm.with256bits();
    final secretBox = await cipher.encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
      aad: headerBytes,
    );

    final out = BytesBuilder(copy: false)
      ..add(_kEnvelopeMagic)
      ..add(_uint32BigEndian(headerBytes.length))
      ..add(headerBytes)
      ..add(secretBox.cipherText)
      ..add(secretBox.mac.bytes);
    return out.toBytes();
  }

  /// Decrypts and authenticates an AEAD envelope created by [encryptBytes].
  Future<Uint8List> decryptBytes(
    List<int> envelope, {
    required String password,
  }) async {
    _requirePassword(password);
    if (envelope.length < _kEnvelopeMagic.length + 4 + _kMacLength) {
      throw const BackupVerificationException('加密備份格式無效（檔案過短）');
    }
    for (var i = 0; i < _kEnvelopeMagic.length; i++) {
      if (envelope[i] != _kEnvelopeMagic[i]) {
        throw const BackupVerificationException('加密備份格式無效（標頭不符）');
      }
    }

    final headerLenOffset = _kEnvelopeMagic.length;
    final headerLength = ByteData.sublistView(
      Uint8List.fromList(envelope),
      headerLenOffset,
      headerLenOffset + 4,
    ).getUint32(0);

    final headerStart = headerLenOffset + 4;
    final headerEnd = headerStart + headerLength;
    if (headerLength <= 0 || headerEnd + _kMacLength > envelope.length) {
      throw const BackupVerificationException('加密備份標頭長度異常');
    }

    final headerBytes = envelope.sublist(headerStart, headerEnd);
    final Map<String, Object?> header;
    try {
      final decoded = jsonDecode(utf8.decode(headerBytes));
      if (decoded is! Map<String, Object?>) {
        throw const BackupVerificationException('加密備份標頭必須為物件');
      }
      header = decoded;
    } on BackupVerificationException {
      rethrow;
    } catch (error) {
      throw BackupVerificationException('加密備份標頭解析失敗：$error');
    }

    final kdf = header['kdf'];
    final cipherName = header['cipher'];
    final memoryKiB = header['memory'];
    final iterations = header['iterations'];
    final parallelism = header['parallelism'];
    final saltB64 = header['salt'];
    final nonceB64 = header['nonce'];
    if (kdf != 'argon2id' ||
        cipherName != 'aes-256-gcm' ||
        memoryKiB is! int ||
        iterations is! int ||
        parallelism is! int ||
        saltB64 is! String ||
        nonceB64 is! String) {
      throw const BackupVerificationException('加密備份演算法或參數不支援');
    }

    final List<int> salt;
    final List<int> nonce;
    try {
      salt = base64Decode(saltB64);
      nonce = base64Decode(nonceB64);
    } catch (error) {
      throw BackupVerificationException('加密備份 salt/nonce 解碼失敗：$error');
    }
    if (salt.length != _kSaltLength || nonce.length != _kNonceLength) {
      throw const BackupVerificationException('加密備份 salt/nonce 長度無效');
    }

    final macStart = envelope.length - _kMacLength;
    final cipherText = envelope.sublist(headerEnd, macStart);
    final macBytes = envelope.sublist(macStart);

    final key = await _deriveKey(
      password: password,
      salt: salt,
      memoryKiB: memoryKiB,
      iterations: iterations,
      parallelism: parallelism,
    );
    final cipher = AesGcm.with256bits();
    try {
      final clear = await cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: key,
        aad: headerBytes,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const BackupVerificationException('解密失敗：備份密碼錯誤或檔案已被竄改');
    } catch (error) {
      throw BackupVerificationException('解密失敗：$error');
    }
  }

  Future<SecretKey> _deriveKey({
    required String password,
    required List<int> salt,
    required int memoryKiB,
    required int iterations,
    required int parallelism,
  }) {
    final kdf = Argon2id(
      parallelism: parallelism,
      memory: memoryKiB,
      iterations: iterations,
      hashLength: _kKeyLength,
    );
    return kdf.deriveKeyFromPassword(password: password, nonce: salt);
  }

  void _requirePassword(String password) {
    if (password.isEmpty) {
      throw ArgumentError.value(password, 'password', '備份密碼不得為空白');
    }
  }

  Uint8List _uint32BigEndian(int value) {
    final data = ByteData(4)..setUint32(0, value);
    return data.buffer.asUint8List();
  }

  Future<void> _replaceFile(File source, File target) async {
    try {
      await source.rename(target.path);
    } on FileSystemException {
      if (await target.exists()) {
        await target.delete();
      }
      await source.rename(target.path);
    }
  }
}
