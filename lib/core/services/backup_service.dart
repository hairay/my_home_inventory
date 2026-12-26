import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

/// User-facing warning required by PRD v1.3 §6.3 for unencrypted local ZIP
/// backups.
const String kUnencryptedBackupWarning = '本機 ZIP 備份未加密，內含個人資料，請妥善保管並避免上傳至公開空間。';

/// Name of the manifest entry inside every backup ZIP.
const String kBackupManifestEntryName = 'manifest.json';

/// Name of the SQLite snapshot entry inside every backup ZIP.
const String kBackupDatabaseEntryName = 'database.sqlite';

/// Parsed metadata stored in `manifest.json` inside a backup ZIP.
final class BackupManifest {
  const BackupManifest({
    required this.formatVersion,
    required this.schemaVersion,
    required this.createdAt,
    required this.encrypted,
    required this.warning,
    required this.databaseFile,
    required this.files,
  });

  final int formatVersion;
  final int schemaVersion;
  final String createdAt;
  final bool encrypted;
  final String warning;
  final String databaseFile;

  /// Map of POSIX entry path (e.g. `database.sqlite`, `media/a.jpg`) to its
  /// lowercase hex SHA-256 digest.
  final Map<String, String> files;

  Map<String, Object?> toJson() => <String, Object?>{
    'formatVersion': formatVersion,
    'schemaVersion': schemaVersion,
    'createdAt': createdAt,
    'encrypted': encrypted,
    'warning': warning,
    'databaseFile': databaseFile,
    'files': files,
  };

  factory BackupManifest.fromJson(Map<String, Object?> json) {
    final formatVersion = json['formatVersion'];
    final schemaVersion = json['schemaVersion'];
    final createdAt = json['createdAt'];
    final encrypted = json['encrypted'];
    final warning = json['warning'];
    final databaseFile = json['databaseFile'];
    final filesRaw = json['files'];

    if (formatVersion is! int ||
        formatVersion != 1 ||
        schemaVersion is! int ||
        createdAt is! String ||
        encrypted is! bool ||
        warning is! String ||
        databaseFile is! String ||
        databaseFile.isEmpty ||
        filesRaw is! Map) {
      throw const BackupVerificationException('manifest.json 欄位格式無效或不支援');
    }

    final files = <String, String>{};
    for (final entry in filesRaw.entries) {
      final key = entry.key;
      final value = entry.value;
      if (key is! String || value is! String || value.length != 64) {
        throw const BackupVerificationException('manifest.json 檔案雜湊格式無效');
      }
      files[key] = value.toLowerCase();
    }

    if (!files.containsKey(databaseFile)) {
      throw const BackupVerificationException('manifest.json 缺少資料庫檔案雜湊');
    }

    return BackupManifest(
      formatVersion: formatVersion,
      schemaVersion: schemaVersion,
      createdAt: createdAt,
      encrypted: encrypted,
      warning: warning,
      databaseFile: databaseFile,
      files: files,
    );
  }
}

/// Summary returned after creating a local backup ZIP.
final class BackupResult {
  const BackupResult({
    required this.zipFile,
    required this.manifest,
    required this.fileCount,
    required this.unencryptedWarning,
  });

  final File zipFile;
  final BackupManifest manifest;
  final int fileCount;
  final String unencryptedWarning;
}

/// Summary returned after a verified backup restore completes.
final class RestoreResult {
  const RestoreResult({
    required this.restoredDatabase,
    required this.restoredMediaCount,
    required this.manifest,
  });

  final File restoredDatabase;
  final int restoredMediaCount;
  final BackupManifest manifest;
}

/// Local ZIP backup & verified restore service (PRD v1.3 §6.3).
///
/// * **Backup**: `SQLite VACUUM INTO` snapshot + `media/` files +
///   `manifest.json` (SHA-256 per file) → written to a `.tmp` file first and
///   atomically promoted over [outputZipFile] so an interruption never
///   corrupts a prior backup or the live database.
/// * **Restore**: extracts into an isolated staging directory → verifies
///   path safety, `manifest.json`, SHA-256 of every file, and
///   `PRAGMA integrity_check` (`ok`) → only after **all** checks pass does it
///   replace the live database and media files. Any failure throws
///   [BackupVerificationException] and leaves existing data untouched.
final class BackupService {
  const BackupService({this.clock = const SystemClock()});

  final Clock clock;

  /// Creates an unencrypted local backup ZIP containing a `VACUUM INTO`
  /// snapshot of [database], all regular files under [mediaDir], and
  /// `manifest.json` with SHA-256 digests.
  Future<BackupResult> createBackup({
    required AppDatabase database,
    required Directory mediaDir,
    required File outputZipFile,
    Future<void> Function()? beforeFinalize,
  }) async {
    await outputZipFile.parent.create(recursive: true);
    final stagingDir = await outputZipFile.parent.createTemp('mhi_bkp_stage_');
    final tempZipFile = File('${outputZipFile.path}.tmp');

    try {
      // 1) Snapshot live SQLite database using VACUUM INTO (must run outside
      //    any transaction).
      final snapshotFile = File(
        p.join(stagingDir.path, kBackupDatabaseEntryName),
      );
      final escapedSnapshotPath = p
          .normalize(snapshotFile.path)
          .replaceAll("'", "''");
      await database.customStatement("VACUUM INTO '$escapedSnapshotPath';");

      // 2) Pack snapshot + media files + manifest.json with SHA-256 digests.
      final archive = Archive();
      final hashes = <String, String>{};

      final dbBytes = await snapshotFile.readAsBytes();
      hashes[kBackupDatabaseEntryName] = _sha256Hex(dbBytes);
      archive.addFile(
        ArchiveFile(kBackupDatabaseEntryName, dbBytes.length, dbBytes),
      );

      if (await mediaDir.exists()) {
        final mediaFiles = <File>[];
        await for (final entity in mediaDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            mediaFiles.add(entity);
          }
        }
        mediaFiles.sort((a, b) => a.path.compareTo(b.path));

        for (final file in mediaFiles) {
          final relPath = p.relative(file.path, from: mediaDir.path);
          final posixRel = p.posix.joinAll(p.split(relPath));
          final entryName = 'media/$posixRel';
          final bytes = await file.readAsBytes();
          hashes[entryName] = _sha256Hex(bytes);
          archive.addFile(ArchiveFile(entryName, bytes.length, bytes));
        }
      }

      final manifest = BackupManifest(
        formatVersion: 1,
        schemaVersion: database.schemaVersion,
        createdAt: clock.now().toUtc().toIso8601String(),
        encrypted: false,
        warning: kUnencryptedBackupWarning,
        databaseFile: kBackupDatabaseEntryName,
        files: hashes,
      );

      final manifestBytes = utf8.encode(
        const JsonEncoder.withIndent('  ').convert(manifest.toJson()),
      );
      archive.addFile(
        ArchiveFile(
          kBackupManifestEntryName,
          manifestBytes.length,
          manifestBytes,
        ),
      );

      // 3) Encode ZIP into a temporary sibling file first (TC-BKP-03).
      final encoded = ZipEncoder().encode(archive);
      await tempZipFile.writeAsBytes(encoded, flush: true);

      if (beforeFinalize != null) {
        await beforeFinalize();
      }

      // 4) Promote temporary ZIP over destination only after full write.
      await _replaceFile(tempZipFile, outputZipFile);

      return BackupResult(
        zipFile: outputZipFile,
        manifest: manifest,
        fileCount: hashes.length,
        unencryptedWarning: kUnencryptedBackupWarning,
      );
    } finally {
      if (await tempZipFile.exists()) {
        await tempZipFile.delete();
      }
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    }
  }

  /// Verifies [zipFile] inside an isolated staging directory (ZIP decode,
  /// path safety, `manifest.json`, SHA-256 of every file, and
  /// `PRAGMA integrity_check`) and replaces [targetDatabaseFile] and
  /// [targetMediaDir] **only** if every check passes.
  Future<RestoreResult> restoreBackup({
    required File zipFile,
    required File targetDatabaseFile,
    required Directory targetMediaDir,
    Future<void> Function()? closeActiveDatabase,
    Future<void> Function()? afterVerifyBeforeReplace,
  }) async {
    if (!await zipFile.exists()) {
      throw const BackupVerificationException('找不到備份 ZIP 檔案');
    }

    await targetDatabaseFile.parent.create(recursive: true);
    final stagingDir = await targetDatabaseFile.parent.createTemp(
      'mhi_rst_stage_',
    );

    try {
      // 1) Decode ZIP strictly (verifies central directory and entry CRCs).
      final Archive archive;
      try {
        final bytes = await zipFile.readAsBytes();
        archive = ZipDecoder().decodeBytes(bytes, verify: true);
      } catch (error) {
        throw BackupVerificationException('備份檔損毀或無法解壓縮：$error');
      }

      // 2) Extract into staging directory with path traversal protection.
      for (final file in archive) {
        if (!file.isFile) continue;
        final normalizedEntry = _validateZipEntryPath(file.name);
        final outPath = p.joinAll(<String>[
          stagingDir.path,
          ...p.posix.split(normalizedEntry),
        ]);
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        final List<int> content;
        try {
          content = file.content as List<int>;
        } catch (error) {
          throw BackupVerificationException(
            '備份檔解壓縮或校驗失敗（$normalizedEntry）：$error',
          );
        }
        await outFile.writeAsBytes(content, flush: true);
      }

      // 3) Parse manifest.json.
      final manifestFile = File(
        p.join(stagingDir.path, kBackupManifestEntryName),
      );
      if (!await manifestFile.exists()) {
        throw const BackupVerificationException('備份檔缺少 manifest.json');
      }
      final BackupManifest manifest;
      try {
        final decoded = jsonDecode(await manifestFile.readAsString());
        if (decoded is! Map<String, Object?>) {
          throw const BackupVerificationException('manifest.json 根節點必須為物件');
        }
        manifest = BackupManifest.fromJson(decoded);
      } on BackupVerificationException {
        rethrow;
      } catch (error) {
        throw BackupVerificationException('manifest.json 解析失敗：$error');
      }

      // 4) Verify SHA-256 for every file declared in manifest (TC-BKP-01).
      for (final entry in manifest.files.entries) {
        final safeEntry = _validateZipEntryPath(entry.key);
        final stagedFile = File(
          p.joinAll(<String>[stagingDir.path, ...p.posix.split(safeEntry)]),
        );
        if (!await stagedFile.exists()) {
          throw BackupVerificationException('備份檔缺少必要檔案：$safeEntry');
        }
        final actualHash = _sha256Hex(await stagedFile.readAsBytes());
        if (actualHash != entry.value) {
          throw BackupVerificationException('SHA-256 校驗失敗：$safeEntry');
        }
      }

      // 5) Open staged DB in isolation and verify PRAGMA integrity_check.
      final stagedDbFile = File(
        p.joinAll(<String>[
          stagingDir.path,
          ...p.posix.split(_validateZipEntryPath(manifest.databaseFile)),
        ]),
      );
      await _verifySqliteIntegrity(stagedDbFile);

      // 6) Optional hook to simulate interruption before modifying live files.
      if (afterVerifyBeforeReplace != null) {
        await afterVerifyBeforeReplace();
      }

      // 7) All checks passed → close live DB (if provided) and replace files.
      if (closeActiveDatabase != null) {
        await closeActiveDatabase();
      }

      final dbTemp = File('${targetDatabaseFile.path}.restore_tmp');
      await stagedDbFile.copy(dbTemp.path);
      await _replaceFile(dbTemp, targetDatabaseFile);
      await _deleteIfExists(File('${targetDatabaseFile.path}-wal'));
      await _deleteIfExists(File('${targetDatabaseFile.path}-shm'));

      var restoredMediaCount = 0;
      await targetMediaDir.create(recursive: true);
      final stagedMediaDir = Directory(p.join(stagingDir.path, 'media'));
      if (await stagedMediaDir.exists()) {
        await for (final entity in stagedMediaDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final relPath = p.relative(entity.path, from: stagedMediaDir.path);
          final dest = File(p.join(targetMediaDir.path, relPath));
          await dest.parent.create(recursive: true);
          await entity.copy(dest.path);
          restoredMediaCount++;
        }
      }

      return RestoreResult(
        restoredDatabase: targetDatabaseFile,
        restoredMediaCount: restoredMediaCount,
        manifest: manifest,
      );
    } finally {
      if (await stagingDir.exists()) {
        await stagingDir.delete(recursive: true);
      }
    }
  }

  Future<void> _verifySqliteIntegrity(File stagedDbFile) async {
    final checkDb = AppDatabase(NativeDatabase(stagedDbFile));
    try {
      final rows = await checkDb.customSelect('PRAGMA integrity_check;').get();
      if (rows.length != 1) {
        throw const BackupVerificationException('SQLite integrity_check 回傳異常');
      }
      final status = rows.single.data.values.first;
      if (status != 'ok') {
        throw BackupVerificationException('SQLite integrity_check 失敗：$status');
      }
    } on BackupVerificationException {
      rethrow;
    } catch (error) {
      throw BackupVerificationException('無法開啟或驗證還原資料庫：$error');
    } finally {
      await checkDb.close();
    }
  }

  String _validateZipEntryPath(String rawName) {
    final normalized = rawName.replaceAll(r'\', '/');
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        normalized.contains('\u0000')) {
      throw BackupVerificationException('備份檔包含不安全路徑：$rawName');
    }
    final parts = p.posix.split(normalized);
    if (parts.any((part) => part == '..' || part.isEmpty || part == '.')) {
      throw BackupVerificationException('備份檔包含路徑逃逸：$rawName');
    }
    return parts.join('/');
  }

  Future<void> _replaceFile(File source, File target) async {
    try {
      await source.rename(target.path);
    } on FileSystemException {
      // Windows rename does not always overwrite an existing target cleanly.
      if (await target.exists()) {
        await target.delete();
      }
      await source.rename(target.path);
    }
  }

  Future<void> _deleteIfExists(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }

  String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();
}
