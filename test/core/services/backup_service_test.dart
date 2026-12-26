import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/services/backup_service.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../helpers/fixed_clock.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 26, 8, 0);

void main() {
  late Directory tempRoot;
  late BackupService service;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('mhi_backup_test_');
    service = BackupService(clock: FixedClock(_t0));
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  Future<(File, Directory)> seedDatabaseWithMedia({
    required String subDir,
    required String itemName,
    required String mediaContent,
  }) async {
    final dir = Directory(p.join(tempRoot.path, subDir));
    final dbFile = File(p.join(dir.path, 'app.sqlite'));
    final mediaDir = Directory(p.join(dir.path, 'media'));
    await mediaDir.create(recursive: true);

    final db = AppDatabase(NativeDatabase(dbFile));
    final nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
    final items = DriftItemRepository(db, clock: FixedClock(_t0));
    final space = await nodes.createSpace('廚房', TemplateType.fridge);
    await items.createItem(nodeId: space.id, name: itemName);
    await db.close();

    final photo = File(p.join(mediaDir.path, 'photos', 'item.txt'));
    await photo.parent.create(recursive: true);
    await photo.writeAsString(mediaContent);

    return (dbFile, mediaDir);
  }

  Future<List<String>> readItemNames(File dbFile) async {
    final db = AppDatabase(NativeDatabase(dbFile));
    try {
      final rows = await db.select(db.items).get();
      return rows.map((row) => row.name).toList();
    } finally {
      await db.close();
    }
  }

  test(
    'createBackup + restoreBackup round-trips DB and media with warning',
    () async {
      final (sourceDbFile, sourceMediaDir) = await seedDatabaseWithMedia(
        subDir: 'src',
        itemName: '義美鮮乳',
        mediaContent: 'photo-bytes-v1',
      );
      final backupZip = File(p.join(tempRoot.path, 'backups', 'local.zip'));

      final sourceDb = AppDatabase(NativeDatabase(sourceDbFile));
      final BackupResult result;
      try {
        result = await service.createBackup(
          database: sourceDb,
          mediaDir: sourceMediaDir,
          outputZipFile: backupZip,
        );
      } finally {
        await sourceDb.close();
      }

      expect(await backupZip.exists(), isTrue);
      expect(result.manifest.encrypted, isFalse);
      expect(result.unencryptedWarning, contains('未加密'));
      expect(result.fileCount, 2); // database.sqlite + media/photos/item.txt
      expect(
        result.manifest.files.keys,
        containsAll(<String>['database.sqlite', 'media/photos/item.txt']),
      );

      final restoreDir = Directory(p.join(tempRoot.path, 'restored'));
      final restoredDbFile = File(p.join(restoreDir.path, 'app.sqlite'));
      final restoredMediaDir = Directory(p.join(restoreDir.path, 'media'));

      final restoreResult = await service.restoreBackup(
        zipFile: backupZip,
        targetDatabaseFile: restoredDbFile,
        targetMediaDir: restoredMediaDir,
      );

      expect(restoreResult.restoredMediaCount, 1);
      expect(await readItemNames(restoredDbFile), <String>['義美鮮乳']);
      expect(
        await File(p.join(restoredMediaDir.path, 'photos', 'item.txt'))
            .readAsString(),
        'photo-bytes-v1',
      );
    },
  );

  test(
    'TC-BKP-01: tampering 1 byte in ZIP rejects restore and preserves DB',
    () async {
      final (sourceDbFile, sourceMediaDir) = await seedDatabaseWithMedia(
        subDir: 'src_tamper',
        itemName: '原始資料',
        mediaContent: 'media-v1',
      );
      final backupZip = File(p.join(tempRoot.path, 'backups', 'tampered.zip'));
      final sourceDb = AppDatabase(NativeDatabase(sourceDbFile));
      try {
        await service.createBackup(
          database: sourceDb,
          mediaDir: sourceMediaDir,
          outputZipFile: backupZip,
        );
      } finally {
        await sourceDb.close();
      }

      // Flip 1 byte in the middle of the ZIP file.
      final bytes = await backupZip.readAsBytes();
      bytes[bytes.length ~/ 2] ^= 0x01;
      await backupZip.writeAsBytes(bytes, flush: true);

      final (targetDbFile, targetMediaDir) = await seedDatabaseWithMedia(
        subDir: 'live_tamper',
        itemName: '既有正式資料',
        mediaContent: 'live-media',
      );

      await expectLater(
        service.restoreBackup(
          zipFile: backupZip,
          targetDatabaseFile: targetDbFile,
          targetMediaDir: targetMediaDir,
        ),
        throwsA(isA<BackupVerificationException>()),
      );

      // Existing live DB and media must remain completely untouched.
      expect(await readItemNames(targetDbFile), <String>['既有正式資料']);
      expect(
        await File(p.join(targetMediaDir.path, 'photos', 'item.txt'))
            .readAsString(),
        'live-media',
      );
    },
  );

  test('TC-BKP-01b: valid ZIP with modified manifest hash rejects restore', () async {
    final (sourceDbFile, sourceMediaDir) = await seedDatabaseWithMedia(
      subDir: 'src_hash',
      itemName: '來源品項',
      mediaContent: 'hello',
    );
    final backupZip = File(p.join(tempRoot.path, 'backups', 'bad_hash.zip'));
    final sourceDb = AppDatabase(NativeDatabase(sourceDbFile));
    try {
      await service.createBackup(
        database: sourceDb,
        mediaDir: sourceMediaDir,
        outputZipFile: backupZip,
      );
    } finally {
      await sourceDb.close();
    }

    // Re-pack a valid ZIP with a tampered media file so CRC passes and SHA-256
    // catches it.
    final decoded = ZipDecoder().decodeBytes(await backupZip.readAsBytes());
    final rebuilt = Archive();
    for (final file in decoded) {
      if (file.name == 'media/photos/item.txt') {
        final modified = utf8.encode('tampered');
        rebuilt.addFile(ArchiveFile(file.name, modified.length, modified));
      } else {
        rebuilt.addFile(file);
      }
    }
    await backupZip.writeAsBytes(ZipEncoder().encode(rebuilt), flush: true);

    final (targetDbFile, targetMediaDir) = await seedDatabaseWithMedia(
      subDir: 'live_hash',
      itemName: '保留中的資料',
      mediaContent: 'keep-me',
    );

    await expectLater(
      service.restoreBackup(
        zipFile: backupZip,
        targetDatabaseFile: targetDbFile,
        targetMediaDir: targetMediaDir,
      ),
      throwsA(
        isA<BackupVerificationException>().having(
          (e) => e.message,
          'message',
          contains('SHA-256'),
        ),
      ),
    );
    expect(await readItemNames(targetDbFile), <String>['保留中的資料']);
    expect(
      await File(p.join(targetMediaDir.path, 'photos', 'item.txt'))
          .readAsString(),
      'keep-me',
    );
  });

  test(
    'TC-BKP-03: interruption during backup preserves prior ZIP and live DB',
    () async {
      final (sourceDbFile, sourceMediaDir) = await seedDatabaseWithMedia(
        subDir: 'src_crash',
        itemName: '舊版物品',
        mediaContent: 'old-media',
      );
      final backupZip = File(p.join(tempRoot.path, 'backups', 'latest.zip'));

      // Create a valid initial backup.
      final db1 = AppDatabase(NativeDatabase(sourceDbFile));
      try {
        await service.createBackup(
          database: db1,
          mediaDir: sourceMediaDir,
          outputZipFile: backupZip,
        );
      } finally {
        await db1.close();
      }
      final initialZipBytes = await backupZip.readAsBytes();

      // Mutate DB and simulate a crash before promoting the new ZIP.
      final db2 = AppDatabase(NativeDatabase(sourceDbFile));
      try {
        final nodes = DriftNodeRepository(db2, clock: FixedClock(_t0));
        final items = DriftItemRepository(db2, clock: FixedClock(_t0));
        final space = (await nodes.listActiveChildren(null)).first;
        await items.createItem(nodeId: space.id, name: '新版物品');

        await expectLater(
          service.createBackup(
            database: db2,
            mediaDir: sourceMediaDir,
            outputZipFile: backupZip,
            beforeFinalize: () async => throw StateError('simulated crash'),
          ),
          throwsStateError,
        );
      } finally {
        await db2.close();
      }

      // Prior backup ZIP must remain intact and no .tmp residue should remain.
      expect(await backupZip.readAsBytes(), equals(initialZipBytes));
      expect(await File('${backupZip.path}.tmp').exists(), isFalse);
      // Live DB must still contain both items.
      expect(
        await readItemNames(sourceDbFile),
        containsAll(<String>['舊版物品', '新版物品']),
      );
    },
  );

  test(
    'TC-BKP-03b: interruption before restore replace preserves live DB',
    () async {
      final (sourceDbFile, sourceMediaDir) = await seedDatabaseWithMedia(
        subDir: 'src_rst_crash',
        itemName: '備份資料',
        mediaContent: 'backup-media',
      );
      final backupZip = File(p.join(tempRoot.path, 'backups', 'ok.zip'));
      final sourceDb = AppDatabase(NativeDatabase(sourceDbFile));
      try {
        await service.createBackup(
          database: sourceDb,
          mediaDir: sourceMediaDir,
          outputZipFile: backupZip,
        );
      } finally {
        await sourceDb.close();
      }

      final (targetDbFile, targetMediaDir) = await seedDatabaseWithMedia(
        subDir: 'live_rst_crash',
        itemName: '正式資料',
        mediaContent: 'live-media',
      );

      await expectLater(
        service.restoreBackup(
          zipFile: backupZip,
          targetDatabaseFile: targetDbFile,
          targetMediaDir: targetMediaDir,
          afterVerifyBeforeReplace: () async =>
              throw StateError('simulated restore crash'),
        ),
        throwsStateError,
      );

      expect(await readItemNames(targetDbFile), <String>['正式資料']);
      expect(
        await File(p.join(targetMediaDir.path, 'photos', 'item.txt'))
            .readAsString(),
        'live-media',
      );
    },
  );

  test(
    'rejects ZIP entry path traversal before touching target directory',
    () async {
      final evilArchive = Archive()
        ..addFile(ArchiveFile('../escape.txt', 4, utf8.encode('evil')));
      final evilZip = File(p.join(tempRoot.path, 'evil.zip'));
      await evilZip.writeAsBytes(ZipEncoder().encode(evilArchive), flush: true);

      final (targetDbFile, targetMediaDir) = await seedDatabaseWithMedia(
        subDir: 'live_evil',
        itemName: '安全資料',
        mediaContent: 'safe',
      );

      await expectLater(
        service.restoreBackup(
          zipFile: evilZip,
          targetDatabaseFile: targetDbFile,
          targetMediaDir: targetMediaDir,
        ),
        throwsA(
          isA<BackupVerificationException>().having(
            (e) => e.message,
            'message',
            contains('路徑逃逸'),
          ),
        ),
      );
      expect(await readItemNames(targetDbFile), <String>['安全資料']);
    },
  );
}
