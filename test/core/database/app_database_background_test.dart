import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';

import '../../helpers/test_database.dart';

/// Verifies the production executor path — [AppDatabase.open], which runs
/// [NativeDatabase.createInBackground] on a background isolate — against a
/// real file database.
void main() {
  test('AppDatabase.open（背景 isolate 檔案庫）：建庫、寫入、重開後資料保留', () async {
    final dir = await Directory.systemTemp.createTemp('mhi_bg_');
    addTearDown(() => deleteTempDirectory(dir));
    final dbFile = File(
      '${dir.path}${Platform.pathSeparator}background_test.db',
    );

    // Opening triggers onCreate migrations and the beforeOpen PRAGMAs on the
    // background isolate.
    final db = AppDatabase.open(dbFile);
    await db.customSelect('SELECT 1 AS one').getSingle();

    final tables = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table'"
          " AND name NOT LIKE 'sqlite_%'",
        )
        .get();
    final mainTables = tables
        .map((row) => row.read<String>('name'))
        .where((name) => !name.startsWith('items_fts_'))
        .toSet();
    expect(mainTables, hasLength(11));
    expect(
      mainTables,
      containsAll([
        'nodes',
        'items',
        'item_lots',
        'inventory_logs',
        'media',
        'identifiers',
        'barcode_cache',
        'tags',
        'item_tags',
        'saved_filters',
        'items_fts',
      ]),
    );

    await db.customStatement(
      "INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)"
      " VALUES ('space1', '客廳', 'SPACE', 'CUSTOM', '/space1/', 1000)",
    );
    await db.close();

    // Tear-downs run LIFO: this `close` runs before deleteTempDirectory.
    final reopened = AppDatabase.open(dbFile);
    addTearDown(reopened.close);
    final nodes = await reopened.customSelect('SELECT id FROM nodes').get();
    expect(nodes.map((row) => row.read<String>('id')), ['space1']);
  });
}
