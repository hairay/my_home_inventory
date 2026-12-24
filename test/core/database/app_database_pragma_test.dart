import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';

import '../../helpers/test_database.dart';

void main() {
  group('beforeOpen PRAGMA 設定', () {
    test('In-memory 資料庫：foreign_keys 開啟、journal_mode 為 memory', () async {
      // 此案例僅能鑑別 foreign_keys：in-memory 資料庫不支援 WAL，journal_mode
      // 恆為 'memory'（與設定值無關），WAL 行為由下方檔案資料庫案例驗證。
      final db = createTestDatabase();

      final fk = await db
          .customSelect('SELECT foreign_keys FROM pragma_foreign_keys')
          .getSingle();
      expect(fk.read<int>('foreign_keys'), 1);

      // In-memory databases cannot use WAL; SQLite reports 'memory'.
      final mode = await db
          .customSelect('SELECT journal_mode FROM pragma_journal_mode')
          .getSingle();
      expect(mode.read<String>('journal_mode'), 'memory');
    });

    test(
      '檔案資料庫：WAL、synchronous=NORMAL、busy_timeout=5000、foreign_keys 皆生效',
      () async {
        final dir = await Directory.systemTemp.createTemp('mhi_pragma_');
        final dbFile = File(
          '${dir.path}${Platform.pathSeparator}pragma_test.db',
        );
        final db = AppDatabase(NativeDatabase(dbFile));
        addTearDown(() async {
          await db.close();
          await deleteTempDirectory(dir);
        });

        // Trigger the opening sequence so beforeOpen has run.
        await db.customSelect('SELECT 1 AS one').getSingle();

        final mode = await db
            .customSelect('SELECT journal_mode FROM pragma_journal_mode')
            .getSingle();
        expect(mode.read<String>('journal_mode'), 'wal');

        // NORMAL == 1. The pragma table-valued functions expose a single
        // value column whose name varies per pragma, so read positionally.
        final synchronous = await db
            .customSelect('SELECT * FROM pragma_synchronous')
            .getSingle();
        expect(synchronous.data.values.single, 1);

        final busyTimeout = await db
            .customSelect('SELECT * FROM pragma_busy_timeout')
            .getSingle();
        expect(busyTimeout.data.values.single, 5000);

        final fk = await db
            .customSelect('SELECT foreign_keys FROM pragma_foreign_keys')
            .getSingle();
        expect(fk.read<int>('foreign_keys'), 1);
      },
    );

    test('關閉後重新開啟同一檔案：不重跑 onCreate 且資料保留', () async {
      final dir = await Directory.systemTemp.createTemp('mhi_reopen_');
      addTearDown(() => deleteTempDirectory(dir));
      final dbFile = File('${dir.path}${Platform.pathSeparator}reopen_test.db');

      final first = AppDatabase(NativeDatabase(dbFile));
      await first.customSelect('SELECT 1 AS one').getSingle();
      await first.customStatement(
        "INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)"
        " VALUES ('space1', '客廳', 'SPACE', 'CUSTOM', '/space1/', 1000)",
      );
      await first.close();

      final second = AppDatabase(NativeDatabase(dbFile));
      addTearDown(second.close);
      // If drift treated this as a fresh database, onCreate would re-run the
      // DDL and fail with "table already exists", making this select throw.
      await second.customSelect('SELECT 1 AS one').getSingle();

      final nodes = await second.customSelect('SELECT id FROM nodes').get();
      expect(nodes.map((row) => row.read<String>('id')), ['space1']);

      final version = await second
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(version.read<int>('user_version'), 1);
    });
  });
}
