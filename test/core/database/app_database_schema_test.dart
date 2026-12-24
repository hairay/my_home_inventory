import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart' show SqliteException;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';

import '../../helpers/test_database.dart';

const _tenTables = [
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
];

const _fourteenIndexes = [
  'idx_nodes_parent',
  'idx_nodes_path',
  'idx_nodes_delete_batch',
  'idx_items_node',
  'idx_items_barcode',
  'idx_items_delete_batch',
  'idx_lots_item',
  'idx_lots_expiry',
  'idx_logs_item_time',
  'idx_media_item',
  'idx_media_deleted',
  'uq_identifiers_active',
  'idx_identifiers_target',
  'uq_tags_name_active',
];

/// DDL foreign keys as `from>referencedTable.to:ON_DELETE` triples.
const _foreignKeys = <String, Set<String>>{
  'nodes': {'parent_id>nodes.id:RESTRICT'},
  'items': {'node_id>nodes.id:RESTRICT'},
  'item_lots': {'item_id>items.id:CASCADE'},
  'media': {'item_id>items.id:CASCADE'},
  'item_tags': {'item_id>items.id:CASCADE', 'tag_id>tags.id:CASCADE'},
};

/// Normalises a SQL default literal for comparison: strips outer quotes and
/// canonicalises numbers, so `'TWD'`, `"TWD"` and `TWD` compare equal, and
/// `0`, `0.0`, `1` and `1.0` compare equal as numbers.
String _normalizeDefaultLiteral(String raw) {
  var text = raw.trim();
  if (text.length >= 2 &&
      ((text.startsWith("'") && text.endsWith("'")) ||
          (text.startsWith('"') && text.endsWith('"')))) {
    text = text.substring(1, text.length - 1);
  }
  final asNumber = double.tryParse(text);
  return asNumber?.toString() ?? text;
}

/// Normalises generated SQL for substring checks by dropping quotes and
/// whitespace.
String _normalizeSql(String sql) => sql.replaceAll(RegExp(r'[\s"]+'), '');

/// Renders a Drift column's DEFAULT literal using drift's own CREATE TABLE
/// rendering; returns null when the column declares no default.
String? _renderedDefault(
  drift.GenerationContext context,
  drift.GeneratedColumn column,
) {
  final defaultValue = column.defaultValue;
  if (defaultValue == null) return null;
  context.buffer.clear();
  defaultValue.writeInto(context);
  return context.sql;
}

/// Renders a Drift column definition (type + constraints) the same way drift
/// writes CREATE TABLE statements.
String _renderedColumnDefinition(
  drift.GenerationContext context,
  drift.GeneratedColumn column,
) {
  context.buffer.clear();
  column.writeColumnDefinition(context);
  return context.sql;
}

Future<void> _insertSpace(AppDatabase db, [String id = 'space1']) async {
  await db.customStatement(
    "INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)"
    " VALUES (?, '客廳', 'SPACE', 'CUSTOM', ?, 1000)",
    [id, '/$id/'],
  );
}

Future<void> _insertContainer(
  AppDatabase db, {
  String id = 'box1',
  String parentId = 'space1',
}) async {
  await db.customStatement(
    "INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)"
    " VALUES (?, ?, '收納箱', 'CONTAINER', 'CUSTOM', ?, 1000)",
    [id, parentId, '/$parentId/$id/'],
  );
}

Future<void> _insertItem(
  AppDatabase db, {
  String id = 'item1',
  String nodeId = 'box1',
  String name = '護照',
}) async {
  await db.customStatement(
    'INSERT INTO items (id, node_id, name, updated_at) VALUES (?, ?, ?, 1000)',
    [id, nodeId, name],
  );
}

Future<int> _count(AppDatabase db, String table) async {
  final row = await db
      .customSelect('SELECT COUNT(*) AS n FROM $table')
      .getSingle();
  return row.read<int>('n');
}

Matcher _rejects() => throwsA(isA<SqliteException>());

void main() {
  group('AppDatabase.onCreate 建置的 schema', () {
    test('sqlite_master 含 11 張表、14 個索引與 1 個軟刪除 trigger', () async {
      final db = createTestDatabase();
      final rows = await db
          .customSelect(
            "SELECT type, name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
          )
          .get();

      final tables = rows
          .where((row) => row.read<String>('type') == 'table')
          .map((row) => row.read<String>('name'))
          // items_fts_data/idx/content/docsize/config are FTS5 shadow tables
          // auto-created alongside the virtual table.
          .where((name) => !name.startsWith('items_fts_'))
          .toSet();
      expect(tables, hasLength(11));
      expect(tables, containsAll([..._tenTables, 'items_fts']));

      final indexes = rows
          .where((row) => row.read<String>('type') == 'index')
          .map((row) => row.read<String>('name'))
          .toSet();
      expect(indexes, hasLength(14));
      expect(indexes, containsAll(_fourteenIndexes));

      final triggers = rows
          .where((row) => row.read<String>('type') == 'trigger')
          .map((row) => row.read<String>('name'))
          .toSet();
      expect(triggers, {'trg_items_after_soft_delete'});
    });

    test('items_fts 以 USING fts5 與 trigram tokenizer 建立', () async {
      final db = createTestDatabase();
      final row = await db
          .customSelect(
            "SELECT sql FROM sqlite_master WHERE name = 'items_fts'",
          )
          .getSingle();
      final sql = row.read<String>('sql');
      expect(sql.toUpperCase(), contains('USING FTS5'));
      expect(sql, contains("tokenize = 'trigram'"));
    });

    test('foreign_keys 已啟用，且 SQLite 版本 >= 3.34.0', () async {
      final db = createTestDatabase();
      final fk = await db
          .customSelect('SELECT foreign_keys FROM pragma_foreign_keys')
          .getSingle();
      expect(fk.read<int>('foreign_keys'), 1);

      final version = await db
          .customSelect('SELECT sqlite_version() AS version')
          .getSingle();
      final parts = version
          .read<String>('version')
          .split('.')
          .map((part) => int.parse(part))
          .toList();
      final encoded = parts.length >= 3
          ? parts[0] * 10000 + parts[1] * 100 + parts[2]
          : parts[0] * 10000 + parts[1] * 100;
      expect(
        encoded,
        greaterThanOrEqualTo(3 * 10000 + 34 * 100),
        reason: 'bundled sqlite_version() = ${parts.join('.')}',
      );
    });

    test('10 張一般表的欄位順序、NOT NULL、PK 與 SQL 型別與 DDL 完全一致', () async {
      final db = createTestDatabase();
      final driftTables = {
        for (final table in db.allTables) table.actualTableName: table,
      };
      // Reuses drift's own CREATE TABLE type rendering, so the comparison is
      // authoritative rather than a hand-written mapping.
      final generationContext = drift.GenerationContext.fromDb(db);

      for (final name in _tenTables) {
        final table = driftTables[name]!;
        final infoRows = await db
            .customSelect('PRAGMA table_info($name)')
            .get();
        final driftColumns = table.$columns;

        expect(
          driftColumns.map((column) => column.name),
          orderedEquals(infoRows.map((row) => row.read<String>('name'))),
          reason: 'column order of $name',
        );

        for (final row in infoRows) {
          final columnName = row.read<String>('name');
          final driftColumn = driftColumns.firstWhere(
            (column) => column.name == columnName,
          );
          final isPrimaryKey = table.$primaryKey.contains(driftColumn);

          expect(
            !driftColumn.$nullable,
            row.read<int>('notnull') == 1,
            reason: 'NOT NULL mismatch on $name.$columnName',
          );
          expect(
            row.read<int>('pk') > 0,
            isPrimaryKey,
            reason: 'primary key mismatch on $name.$columnName',
          );
          expect(
            driftColumn.type.sqlTypeName(generationContext),
            row.read<String>('type'),
            reason: 'SQL type mismatch on $name.$columnName',
          );
        }
      }
    });

    test('有預設值的欄位其 dflt_value 與 Drift withDefault 渲染一致', () async {
      final db = createTestDatabase();
      final driftTables = {
        for (final table in db.allTables) table.actualTableName: table,
      };
      final generationContext = drift.GenerationContext.fromDb(db);

      for (final name in _tenTables) {
        final table = driftTables[name]!;
        final infoRows = await db
            .customSelect('PRAGMA table_info($name)')
            .get();

        for (final row in infoRows) {
          final columnName = row.read<String>('name');
          final driftColumn = table.$columns.firstWhere(
            (column) => column.name == columnName,
          );
          // SQLite reports the raw literal, e.g. `'TWD'`, `0` or `1`.
          final ddlDefault = row.data['dflt_value'] as String?;
          final driftDefault = _renderedDefault(generationContext, driftColumn);

          expect(
            driftDefault == null,
            ddlDefault == null,
            reason:
                'DEFAULT presence mismatch on $name.$columnName '
                '(ddl=$ddlDefault, drift=$driftDefault)',
          );
          if (ddlDefault != null && driftDefault != null) {
            expect(
              _normalizeDefaultLiteral(driftDefault),
              _normalizeDefaultLiteral(ddlDefault),
              reason: 'DEFAULT mismatch on $name.$columnName',
            );
          }
        }
      }
    });

    test('外鍵（table、from、to、on_delete）與 DDL 及 Drift references 宣告一致', () async {
      final db = createTestDatabase();
      final driftTables = {
        for (final table in db.allTables) table.actualTableName: table,
      };
      final generationContext = drift.GenerationContext.fromDb(db);

      for (final name in _tenTables) {
        final expected = _foreignKeys[name] ?? const <String>{};
        final rows = await db
            .customSelect('PRAGMA foreign_key_list($name)')
            .get();
        final actual = rows
            .map(
              (row) =>
                  '${row.read<String>('from')}>'
                  '${row.read<String>('table')}.'
                  '${row.read<String>('to')}:'
                  '${row.read<String>('on_delete')}',
            )
            .toSet();
        expect(actual, expected, reason: 'foreign keys of $name');

        // Drift side: each declared `.references(...)` must render the same
        // REFERENCES clause drift would put into CREATE TABLE.
        for (final entry in expected) {
          final from = entry.split('>')[0];
          final referenced = entry.split('>')[1].split(':')[0];
          final action = entry.split(':').last;
          final driftColumn = driftTables[name]!.$columns.firstWhere(
            (column) => column.name == from,
          );
          final definition = _normalizeSql(
            _renderedColumnDefinition(generationContext, driftColumn),
          );
          expect(
            definition,
            contains(
              _normalizeSql(
                'REFERENCES ${referenced.split('.')[0]} '
                '(${referenced.split('.')[1]}) ON DELETE $action',
              ),
            ),
            reason: 'drift rendering of $name.$from',
          );
        }
      }
    });
  });

  group('DDL CHECK 約束', () {
    test("SPACE 節點帶 parent_id 應被 CHECK (node_type != 'SPACE' OR parent_id IS NULL) 拒絕", () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)"
          " VALUES ('n_bad', 'space1', '非法空間', 'SPACE', 'CUSTOM', '/space1/n_bad/', 1000)",
        ),
        _rejects(),
      );
    });

    test('item_lots.quantity = -1 應被拒絕', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO item_lots (id, item_id, quantity, updated_at)"
          " VALUES ('lot_bad', 'item1', -1, 1000)",
        ),
        _rejects(),
      );
    });

    test('item_lots.price = -1 應被拒絕', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO item_lots (id, item_id, updated_at, price)"
          " VALUES ('lot_bad', 'item1', 1000, -1)",
        ),
        _rejects(),
      );
    });

    test('items.remind_days_before = 0 與 31 應被拒絕（僅接受 1–30）', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      for (final days in [0, 31]) {
        await expectLater(
          db.customStatement(
            'INSERT INTO items (id, node_id, name, remind_days_before, updated_at)'
            " VALUES (?, 'box1', '問題品項', ?, 1000)",
            ['item_bad_$days', days],
          ),
          _rejects(),
        );
      }
    });

    test('items.layout_x = 1.5 應被拒絕（僅接受 0.0–1.0）', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await expectLater(
        db.customStatement(
          'INSERT INTO items (id, node_id, name, layout_x, updated_at)'
          " VALUES ('item_bad', 'box1', '問題品項', 1.5, 1000)",
        ),
        _rejects(),
      );
    });

    test('items.min_quantity = -1 應被拒絕', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO items (id, node_id, name, min_quantity, updated_at)"
          " VALUES ('item_bad', 'box1', '問題品項', -1, 1000)",
        ),
        _rejects(),
      );
    });

    test("nodes.node_type = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await expectLater(
        db.customStatement(
          "INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)"
          " VALUES ('n_bad', '非法節點', 'FOO', 'CUSTOM', '/n_bad/', 1000)",
        ),
        _rejects(),
      );
    });

    test("nodes.template_type = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await expectLater(
        db.customStatement(
          "INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)"
          " VALUES ('n_bad', '非法節點', 'CONTAINER', 'FOO', '/n_bad/', 1000)",
        ),
        _rejects(),
      );
    });

    test("media.media_type = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO media (id, item_id, file_path, media_type, created_at, updated_at)"
          " VALUES ('m_bad', 'item1', 'photos/x.jpg', 'FOO', 1000, 1000)",
        ),
        _rejects(),
      );
    });

    test("barcode_cache.source = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await expectLater(
        db.customStatement(
          "INSERT INTO barcode_cache (barcode, product_name, source, updated_at)"
          " VALUES ('4710000000000', '未知商品', 'FOO', 1000)",
        ),
        _rejects(),
      );
    });

    test("inventory_logs.action_type = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO inventory_logs (id, item_id, action_type, created_at)"
          " VALUES ('log_bad', 'item1', 'FOO', 1000)",
        ),
        _rejects(),
      );
    });

    test("item_lots.ocr_confidence = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO item_lots (id, item_id, ocr_confidence, updated_at)"
          " VALUES ('lot_bad', 'item1', 'FOO', 1000)",
        ),
        _rejects(),
      );
    });

    test("identifiers.target_type = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
          " VALUES ('id_bad', 'FOO', 'space1', 'QR', 'MYHOME-1', 1000, 1000)",
        ),
        _rejects(),
      );
    });

    test("identifiers.kind = 'FOO' 應被拒絕", () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
          " VALUES ('id_bad', 'NODE', 'space1', 'FOO', 'MYHOME-1', 1000, 1000)",
        ),
        _rejects(),
      );
    });

    test('media.size_bytes = -1 應被拒絕', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          "INSERT INTO media (id, item_id, file_path, media_type, size_bytes, created_at, updated_at)"
          " VALUES ('m_bad', 'item1', 'photos/x.jpg', 'IMAGE', -1, 1000, 1000)",
        ),
        _rejects(),
      );
    });

    test('item_lots.expiry_needs_confirm = 2 應被拒絕（僅接受 0 或 1）', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement(
          'INSERT INTO item_lots (id, item_id, expiry_needs_confirm, updated_at)'
          " VALUES ('lot_bad', 'item1', 2, 1000)",
        ),
        _rejects(),
      );
    });
  });

  group('外鍵約束（PRAGMA foreign_keys = ON）', () {
    test('items.node_id 指向不存在的節點應失敗', () async {
      final db = createTestDatabase();
      await expectLater(
        db.customStatement(
          "INSERT INTO items (id, node_id, name, updated_at)"
          " VALUES ('item_bad', 'ghost_node', '孤兒品項', 1000)",
        ),
        _rejects(),
      );
    });

    test('刪除仍有品項的節點應失敗（ON DELETE RESTRICT）', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await expectLater(
        db.customStatement("DELETE FROM nodes WHERE id = 'box1'"),
        _rejects(),
      );
      expect(await _count(db, 'items'), 1);
    });

    test('刪除品項應連帶刪除其批次、媒體與標籤關聯（ON DELETE CASCADE）', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await db.customStatement(
        "INSERT INTO item_lots (id, item_id, updated_at) VALUES ('lot1', 'item1', 1000)",
      );
      await db.customStatement(
        "INSERT INTO media (id, item_id, file_path, media_type, created_at, updated_at)"
        " VALUES ('m1', 'item1', 'photos/p.jpg', 'IMAGE', 1000, 1000)",
      );
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t1', '重要證件', 1000)",
      );
      await db.customStatement(
        "INSERT INTO item_tags (item_id, tag_id, updated_at) VALUES ('item1', 't1', 1000)",
      );

      await db.customStatement("DELETE FROM items WHERE id = 'item1'");

      expect(await _count(db, 'item_lots'), 0);
      expect(await _count(db, 'media'), 0);
      expect(await _count(db, 'item_tags'), 0);
      // tags 本身不受影響。
      expect(await _count(db, 'tags'), 1);
    });

    test('刪除標籤應連帶刪除 item_tags（ON DELETE CASCADE）', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t1', '重要證件', 1000)",
      );
      await db.customStatement(
        "INSERT INTO item_tags (item_id, tag_id, updated_at) VALUES ('item1', 't1', 1000)",
      );

      await db.customStatement("DELETE FROM tags WHERE id = 't1'");

      expect(await _count(db, 'item_tags'), 0);
      expect(await _count(db, 'items'), 1);
    });
  });

  group('部分唯一索引（WHERE deleted_at IS NULL）', () {
    test('兩筆作用中 identifiers 不得使用相同 kind + code_value', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await db.customStatement(
        "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
        " VALUES ('id1', 'NODE', 'space1', 'QR', 'MYHOME-0001', 1000, 1000)",
      );
      await expectLater(
        db.customStatement(
          "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
          " VALUES ('id2', 'NODE', 'space1', 'QR', 'MYHOME-0001', 1001, 1001)",
        ),
        _rejects(),
      );
    });

    test('identifiers 軟刪除後可新增相同 kind + code_value', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await db.customStatement(
        "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
        " VALUES ('id1', 'NODE', 'space1', 'QR', 'MYHOME-0001', 1000, 1000)",
      );
      await db.customStatement(
        'UPDATE identifiers SET deleted_at = 2000 WHERE id = ?',
        ['id1'],
      );
      await db.customStatement(
        "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
        " VALUES ('id2', 'NODE', 'space1', 'QR', 'MYHOME-0001', 1001, 1001)",
      );
      expect(await _count(db, 'identifiers'), 2);
    });

    test('兩筆作用中 tags 不得同名；軟刪除後可新增同名標籤', () async {
      final db = createTestDatabase();
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t1', '重要證件', 1000)",
      );
      await expectLater(
        db.customStatement(
          "INSERT INTO tags (id, name, updated_at) VALUES ('t2', '重要證件', 1001)",
        ),
        _rejects(),
      );

      await db.customStatement(
        'UPDATE tags SET deleted_at = 2000 WHERE id = ?',
        ['t1'],
      );
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t3', '重要證件', 1002)",
      );
      expect(await _count(db, 'tags'), 2);
    });
  });

  group('FTS5 trigram 全文檢索', () {
    Future<void> seedPassportItem(AppDatabase db) async {
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db, name: '中華民國護照');
      await db.customStatement(
        "INSERT INTO items_fts (item_id, name, notes, tag_names, location_path)"
        " VALUES ('item1', '中華民國護照', '', '', '/客廳/收納箱/')",
      );
    }

    test('4 字中文 phrase「民國護照」可命中 trigram 索引', () async {
      final db = createTestDatabase();
      await seedPassportItem(db);

      final hits = await db
          .customSelect(
            'SELECT item_id FROM items_fts WHERE items_fts MATCH ?',
            variables: [drift.Variable.withString('"民國護照"')],
          )
          .get();
      expect(hits.map((row) => row.read<String>('item_id')), ['item1']);
    });

    test('2 字中文 phrase「護照」不命中（1–2 字查詢須改走 LIKE）', () async {
      final db = createTestDatabase();
      await seedPassportItem(db);

      final hits = await db
          .customSelect(
            'SELECT item_id FROM items_fts WHERE items_fts MATCH ?',
            variables: [drift.Variable.withString('"護照"')],
          )
          .get();
      expect(hits, isEmpty);
    });
  });

  group('trg_items_after_soft_delete trigger', () {
    test('物品軟刪除後應從 items_fts 移除該列', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db, name: '中華民國護照');
      await db.customStatement(
        "INSERT INTO items_fts (item_id, name, notes, tag_names, location_path)"
        " VALUES ('item1', '中華民國護照', '', '', '/客廳/收納箱/')",
      );

      await db.customStatement(
        'UPDATE items SET deleted_at = 2000 WHERE id = ?',
        ['item1'],
      );

      final remaining = await db
          .customSelect('SELECT COUNT(*) AS n FROM items_fts')
          .getSingle();
      expect(remaining.read<int>('n'), 0);
    });

    test('已刪除物品再次更新 deleted_at 不應報錯', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);

      await db.customStatement(
        'UPDATE items SET deleted_at = 2000 WHERE id = ?',
        ['item1'],
      );
      // WHEN OLD.deleted_at IS NULL 為 false，trigger 不觸發、也不會報錯。
      await db.customStatement(
        'UPDATE items SET deleted_at = 3000 WHERE id = ?',
        ['item1'],
      );

      final row = await db
          .customSelect(
            'SELECT deleted_at FROM items WHERE id = ?',
            variables: [drift.Variable.withString('item1')],
          )
          .getSingle();
      expect(row.read<int>('deleted_at'), 3000);
    });
  });

  group('DDL 預設值', () {
    test('僅填必填欄位時 items.currency 預設為 TWD', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);

      final currency = await db
          .customSelect("SELECT currency FROM items WHERE id = 'item1'")
          .getSingle();
      expect(currency.read<String>('currency'), 'TWD');
    });

    test('僅填必填欄位時 nodes.sort_order 預設為 0', () async {
      final db = createTestDatabase();
      await _insertSpace(db);

      final sortOrder = await db
          .customSelect("SELECT sort_order FROM nodes WHERE id = 'space1'")
          .getSingle();
      expect(sortOrder.read<int>('sort_order'), 0);
    });

    test('僅填必填欄位時 item_lots.quantity 預設為 1', () async {
      final db = createTestDatabase();
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);
      await db.customStatement(
        "INSERT INTO item_lots (id, item_id, updated_at) VALUES ('lot1', 'item1', 1000)",
      );

      final quantity = await db
          .customSelect("SELECT quantity FROM item_lots WHERE id = 'lot1'")
          .getSingle();
      expect(quantity.read<double>('quantity'), 1);
    });
  });

  group('TEXT 主鍵 NOT NULL', () {
    test('9 張單欄 TEXT 主鍵表寫入 NULL 主鍵應被 NOT NULL 拒絕', () async {
      final db = createTestDatabase();
      // 外鍵相依的前置資料：nodes -> items -> item_lots。
      await _insertSpace(db);
      await _insertContainer(db);
      await _insertItem(db);

      final insertsWithNullKey = <String, String>{
        'nodes':
            "INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)"
            " VALUES (NULL, 'x', 'CONTAINER', 'CUSTOM', '/space1/nullpk/', 1)",
        'items':
            "INSERT INTO items (id, node_id, name, updated_at)"
            " VALUES (NULL, 'box1', 'x', 1)",
        'item_lots':
            "INSERT INTO item_lots (id, item_id, updated_at)"
            " VALUES (NULL, 'item1', 1)",
        'inventory_logs':
            "INSERT INTO inventory_logs (id, item_id, action_type, created_at)"
            " VALUES (NULL, 'item1', 'CREATE', 1)",
        'media':
            "INSERT INTO media (id, item_id, file_path, media_type, created_at, updated_at)"
            " VALUES (NULL, 'item1', 'photos/p.jpg', 'IMAGE', 1, 1)",
        'identifiers':
            "INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)"
            " VALUES (NULL, 'NODE', 'space1', 'QR', 'NULLPK', 1, 1)",
        'barcode_cache':
            "INSERT INTO barcode_cache (barcode, product_name, source, updated_at)"
            " VALUES (NULL, 'x', 'USER', 1)",
        'tags':
            "INSERT INTO tags (id, name, updated_at)"
            " VALUES (NULL, 'x', 1)",
        'saved_filters':
            "INSERT INTO saved_filters (id, name, filter_json, created_at, updated_at)"
            " VALUES (NULL, 'x', '{}', 1, 1)",
      };

      for (final entry in insertsWithNullKey.entries) {
        await expectLater(
          db.customStatement(entry.value),
          _rejects(),
          reason: 'NULL primary key on ${entry.key} should be rejected',
        );
      }
    });
  });
}
