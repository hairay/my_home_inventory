import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/services/backup_service.dart';
import 'package:my_home_inventory/core/services/encrypted_backup_service.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../helpers/fixed_clock.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 26, 8, 0);

void main() {
  late Directory tempRoot;
  late EncryptedBackupService service;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('mhi_enc_backup_test_');
    // Reduced Argon2id cost only inside unit tests to keep CI fast while
    // exercising the exact same KDF + AEAD code path.
    service = EncryptedBackupService(
      backupService: BackupService(clock: FixedClock(_t0)),
      argon2MemoryKiB: 1024,
      argon2Iterations: 1,
      argon2Parallelism: 1,
    );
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

    final file = File(p.join(mediaDir.path, 'photos', 'item.txt'));
    await file.parent.create(recursive: true);
    await file.writeAsString(mediaContent);
    return (dbFile, mediaDir);
  }

  Future<List<String>> readItemNames(File dbFile) async {
    final db = AppDatabase(NativeDatabase(dbFile));
    try {
      return (await db.select(db.items).get()).map((e) => e.name).toList();
    } finally {
      await db.close();
    }
  }

  test(
    'encrypted backup round-trips DB and media without storing password',
    () async {
      const password = 'SuperSecretBackupPassword!123';
      final (srcDbFile, srcMediaDir) = await seedDatabaseWithMedia(
        subDir: 'src',
        itemName: '加密測試鮮乳',
        mediaContent: 'secret-photo-bytes',
      );
      final encFile = File(p.join(tempRoot.path, 'cloud', 'backup.mhibkp'));

      final srcDb = AppDatabase(NativeDatabase(srcDbFile));
      try {
        final res = await service.createEncryptedBackup(
          database: srcDb,
          mediaDir: srcMediaDir,
          outputFile: encFile,
          password: password,
        );
        expect(res.fileCount, 2);
        expect(res.unencryptedWarning, contains('Argon2id'));
      } finally {
        await srcDb.close();
      }

      final rawBytes = await encFile.readAsBytes();
      expect(
        utf8.decode(rawBytes, allowMalformed: true),
        isNot(contains(password)),
      );

      final restoreDir = Directory(p.join(tempRoot.path, 'restored'));
      final restoredDb = File(p.join(restoreDir.path, 'app.sqlite'));
      final restoredMedia = Directory(p.join(restoreDir.path, 'media'));

      final restoreResult = await service.restoreEncryptedBackup(
        encryptedFile: encFile,
        password: password,
        targetDatabaseFile: restoredDb,
        targetMediaDir: restoredMedia,
      );
      expect(restoreResult.restoredMediaCount, 1);
      expect(await readItemNames(restoredDb), <String>['加密測試鮮乳']);
      expect(
        await File(p.join(restoredMedia.path, 'photos', 'item.txt'))
            .readAsString(),
        'secret-photo-bytes',
      );
    },
  );

  test(
    'TC-BKP-04: wrong password rejects restore and preserves live DB',
    () async {
      final (srcDbFile, srcMediaDir) = await seedDatabaseWithMedia(
        subDir: 'src_wrong_pw',
        itemName: '備份內容',
        mediaContent: 'backup',
      );
      final encFile = File(p.join(tempRoot.path, 'cloud', 'wrong_pw.mhibkp'));
      final srcDb = AppDatabase(NativeDatabase(srcDbFile));
      try {
        await service.createEncryptedBackup(
          database: srcDb,
          mediaDir: srcMediaDir,
          outputFile: encFile,
          password: 'CorrectPassword#1',
        );
      } finally {
        await srcDb.close();
      }

      final (liveDbFile, liveMediaDir) = await seedDatabaseWithMedia(
        subDir: 'live_wrong_pw',
        itemName: '既有正式資料',
        mediaContent: 'live-only',
      );

      await expectLater(
        service.restoreEncryptedBackup(
          encryptedFile: encFile,
          password: 'WrongPassword#2',
          targetDatabaseFile: liveDbFile,
          targetMediaDir: liveMediaDir,
        ),
        throwsA(
          isA<BackupVerificationException>().having(
            (e) => e.message,
            'message',
            contains('密碼錯誤'),
          ),
        ),
      );

      expect(await readItemNames(liveDbFile), <String>['既有正式資料']);
      expect(
        await File(p.join(liveMediaDir.path, 'photos', 'item.txt'))
            .readAsString(),
        'live-only',
      );
    },
  );

  test(
    'tampering 1 byte in encrypted envelope fails AEAD authentication',
    () async {
      final plain = utf8.encode('hello world');
      final envelope = await service.encryptBytes(plain, password: 'pw123');
      envelope[envelope.length - 20] ^= 0x01;

      await expectLater(
        service.decryptBytes(envelope, password: 'pw123'),
        throwsA(isA<BackupVerificationException>()),
      );
    },
  );
}
