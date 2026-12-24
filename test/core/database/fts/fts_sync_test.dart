import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

const _seedTime = 1000;
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

Future<void> _insertSpace(AppDatabase db, String id, String name) async {
  await db.customStatement(
    'INSERT INTO nodes (id, name, node_type, template_type, material_path, updated_at)'
    " VALUES (?, ?, 'SPACE', 'CUSTOM', ?, ?)",
    [id, name, '/$id/', _seedTime],
  );
}

Future<void> _insertContainer(
  AppDatabase db,
  String id,
  String parentId,
  String name,
) async {
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)'
    " VALUES (?, ?, ?, 'CONTAINER', 'CUSTOM', ?, ?)",
    [id, parentId, name, '/$parentId/$id/', _seedTime],
  );
}

Future<void> _insertItem(
  AppDatabase db,
  String id,
  String nodeId,
  String name, {
  String? notes,
}) async {
  await db.customStatement(
    'INSERT INTO items (id, node_id, name, notes, updated_at)'
    ' VALUES (?, ?, ?, ?, ?)',
    [id, nodeId, name, notes, _seedTime],
  );
}

Future<List<Map<String, dynamic>>> _ftsRows(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT item_id, name, notes, tag_names, location_path '
        'FROM items_fts ORDER BY item_id',
      )
      .get();
  return rows.map((row) => Map<String, dynamic>.from(row.data)).toList();
}

Future<int> _ftsCount(AppDatabase db) async {
  final row = await db
      .customSelect('SELECT COUNT(*) AS n FROM items_fts')
      .getSingle();
  return row.read<int>('n');
}

/// 種子資料：書房 → 書櫃 →（相簿）、客廳 → 電視櫃 →（遙控器）。
Future<void> _seedTwoBranches(AppDatabase db) async {
  await _insertSpace(db, 's1', '書房');
  await _insertContainer(db, 'c1', 's1', '書櫃');
  await _insertItem(db, 'i1', 'c1', '相簿', notes: '黑色');
  await _insertSpace(db, 's2', '客廳');
  await _insertContainer(db, 'c2', 's2', '電視櫃');
  await _insertItem(db, 'i2', 'c2', '遙控器');
  await rebuildItemsFts(db);
}

void main() {
  group('syncItemFts', () {
    test('為無 FTS 列的 item 新增列，並計算麵包屑與標籤名稱', () async {
      final db = createTestDatabase();
      await _insertSpace(db, 's1', '書房');
      await _insertContainer(db, 'c1', 's1', '書櫃');
      await _insertItem(db, 'i1', 'c1', '相簿', notes: '黑色');
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t1', '回憶', ?)",
        [_seedTime],
      );
      await db.customStatement(
        "INSERT INTO item_tags (item_id, tag_id, updated_at) VALUES ('i1', 't1', ?)",
        [_seedTime],
      );

      await syncItemFts(db, 'i1');

      final rows = await _ftsRows(db);
      expect(rows, hasLength(1));
      expect(rows.single, {
        'item_id': 'i1',
        'name': '相簿',
        'notes': '黑色',
        'tag_names': '回憶',
        'location_path': '書房 / 書櫃',
      });
    });

    test('item 更新後同步會覆寫 FTS 列內容（含 notes 清空為空字串）', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);

      await db.customStatement(
        "UPDATE items SET name = '燙金相簿', notes = NULL WHERE id = 'i1'",
      );
      await syncItemFts(db, 'i1');

      final rows = await _ftsRows(db);
      expect(rows, hasLength(2));
      expect(rows.first['name'], '燙金相簿');
      expect(rows.first['notes'], '');
      // 其他 item 的 FTS 列不受影響。
      expect(rows.last['name'], '遙控器');
    });

    test('item 已軟刪除時，呼叫後會移除殘留的 FTS 列', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);

      // 先軟刪除（trigger 同時移除 FTS 列），再手動塞入一筆模擬過期索引。
      await db.customStatement(
        "UPDATE items SET deleted_at = 2000 WHERE id = 'i1'",
      );
      await db.customStatement(
        "INSERT INTO items_fts (item_id, name, notes, tag_names, location_path)"
        " VALUES ('i1', '相簿', '黑色', '', '書房 / 書櫃')",
      );
      expect(await _ftsCount(db), 2);

      await syncItemFts(db, 'i1');

      final remaining = await _ftsRows(db);
      expect(remaining, hasLength(1));
      expect(remaining.single['item_id'], 'i2');
    });

    test('item 不存在時為無操作，不拋例外', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);

      await syncItemFts(db, 'ghost');

      expect(await _ftsCount(db), 2);
    });
  });

  group('syncSubtreeFts', () {
    test('只重建子樹內 item 的 FTS 列，子樹外 item 內容不變', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);
      final before = await _ftsRows(db);

      // 子樹內 item 改名但不更新 FTS（模擬基礎表已寫、衍生索引未寫）。
      await db.customStatement(
        "UPDATE items SET name = '燙金相簿' WHERE id = 'i1'",
      );

      await syncSubtreeFts(db, 'c1');

      final after = await _ftsRows(db);
      expect(after, hasLength(2));
      expect(after.first['item_id'], 'i1');
      expect(after.first['name'], '燙金相簿');
      // 子樹外（客廳）item 的 FTS 列內容不變。
      expect(after.last, before.last);
    });

    test('子樹外 item 在基礎表的變更不會被同步進 FTS', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);

      await db.customStatement(
        "UPDATE items SET name = '萬用遙控器' WHERE id = 'i2'",
      );
      await syncSubtreeFts(db, 'c1');

      final rows = await _ftsRows(db);
      expect(rows.last['item_id'], 'i2');
      expect(rows.last['name'], '遙控器');
    });

    test('節點不存在時為無操作，不拋例外', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);
      final before = await _ftsRows(db);

      await syncSubtreeFts(db, 'ghost');

      expect(await _ftsRows(db), before);
    });
  });

  group('rebuildItemsFts', () {
    test('重建後筆數等於作用中 item 數，軟刪除 item 不入索引', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);
      await _insertSpace(db, 's3', '車庫');
      await _insertItem(db, 'i3', 's3', '工具箱');
      await _insertItem(db, 'i4', 's3', '舊輪胎');
      await db.customStatement(
        "UPDATE items SET deleted_at = 2000 WHERE id = 'i4'",
      );
      // 軟刪除 trigger 已清空 i4 的 FTS 列；再清一次模擬索引殘缺。
      await db.customStatement('DELETE FROM items_fts');

      await rebuildItemsFts(db);

      expect(await _ftsCount(db), 3);
      final itemIds = (await _ftsRows(db)).map((row) => row['item_id']);
      expect(itemIds, ['i1', 'i2', 'i3']);
    });

    test('重建會補齊節點改名後的麵包屑', () async {
      final db = createTestDatabase();
      await _seedTwoBranches(db);
      await db.customStatement("UPDATE nodes SET name = '書齋' WHERE id = 's1'");

      await rebuildItemsFts(db);

      final rows = await _ftsRows(db);
      expect(rows.first['location_path'], '書齋 / 書櫃');
    });
  });

  group('FTS 不變量：增量同步與完整重建的結果一致', () {
    test('syncItemFts、syncSubtreeFts、renameNode、moveNode 後的 items_fts 全表快照，與 rebuildItemsFts 逐列逐欄相同', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      // 多層容器：書房 → 書櫃 → 內盒；平行空間 客廳。
      final spaceA = await repo.createSpace('書房', TemplateType.bookshelf);
      final boxB = await repo.createContainer(
        spaceA.id,
        '書櫃',
        TemplateType.movingBox,
      );
      final innerD = await repo.createContainer(
        boxB.id,
        '內盒',
        TemplateType.movingBox,
      );
      final spaceC = await repo.createSpace('客廳', TemplateType.custom);

      // item：備註＋雙標籤的 i1（內盒下）、對照組 i2（客廳下）、軟刪除 i4（書櫃下）。
      await db.customStatement(
        'INSERT INTO items (id, node_id, name, notes, updated_at)'
        " VALUES ('i1', ?, '相簿', '黑色皮面', ?)",
        [innerD.id, _seedTime],
      );
      await db.customStatement(
        'INSERT INTO items (id, node_id, name, updated_at)'
        " VALUES ('i2', ?, '遙控器', ?)",
        [spaceC.id, _seedTime],
      );
      await db.customStatement(
        'INSERT INTO items (id, node_id, name, updated_at)'
        " VALUES ('i4', ?, '舊筆記', ?)",
        [boxB.id, _seedTime],
      );
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t1', '回憶', ?)",
        [_seedTime],
      );
      await db.customStatement(
        "INSERT INTO tags (id, name, updated_at) VALUES ('t2', '收藏', ?)",
        [_seedTime],
      );
      await db.customStatement(
        "INSERT INTO item_tags (item_id, tag_id, updated_at)"
        " VALUES ('i1', 't1', ?)",
        [_seedTime],
      );
      await db.customStatement(
        "INSERT INTO item_tags (item_id, tag_id, updated_at)"
        " VALUES ('i1', 't2', ?)",
        [_seedTime],
      );
      await db.customStatement(
        "UPDATE items SET deleted_at = 2000 WHERE id = 'i4'",
      );

      // 增量同步序列：單 item、子樹、改名、搬移（各自內部呼叫同步 helper）。
      await syncItemFts(db, 'i1');
      await syncItemFts(db, 'i2');
      await syncSubtreeFts(db, spaceA.id);
      await repo.renameNode(boxB.id, '書架');
      await repo.moveNode(innerD.id, spaceC.id);
      await syncItemFts(db, 'i1');
      await syncSubtreeFts(db, spaceC.id);

      final beforeRebuild = await _ftsRows(db);
      // 增量同步不得含軟刪除 item。
      expect(beforeRebuild.map((row) => row['item_id']), ['i1', 'i2']);

      await rebuildItemsFts(db);

      expect(await _ftsRows(db), beforeRebuild);
    });

    test('作用中 item 掛在已軟刪除祖先下：syncItemFts 與 rebuildItemsFts 皆寫入空麵包屑', () async {
      final db = createTestDatabase();
      await _insertSpace(db, 's1', '書房');
      await _insertContainer(db, 'c1', 's1', '書櫃');
      await _insertItem(db, 'i1', 'c1', '相簿');
      // 以 SQL 直接製造「item 作用中、祖先節點已軟刪除」的狀態。
      await db.customStatement(
        "UPDATE nodes SET deleted_at = 2000 WHERE id = 's1'",
      );

      await syncItemFts(db, 'i1');
      final rowsAfterSync = await _ftsRows(db);
      expect(rowsAfterSync, hasLength(1));
      expect(rowsAfterSync.single['location_path'], '');

      await db.customStatement('DELETE FROM items_fts');
      await rebuildItemsFts(db);
      final rowsAfterRebuild = await _ftsRows(db);
      expect(rowsAfterRebuild, hasLength(1));
      expect(rowsAfterRebuild.single['item_id'], 'i1');
      expect(rowsAfterRebuild.single['location_path'], '');
    });
  });
}
