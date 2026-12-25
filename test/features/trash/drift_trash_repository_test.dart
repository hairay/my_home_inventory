import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

final DateTime _deleteTime = DateTime.utc(2026, 1, 1, 12, 0);
final DateTime _restoreTime = DateTime.utc(2026, 1, 10, 9, 0);
final int _deleteMillis = _deleteTime.millisecondsSinceEpoch;
final int _restoreMillis = _restoreTime.millisecondsSinceEpoch;
const int _seedTime = 1000;

/// purge 測試的時間軸：T 為執行日，T−31/T−29 為軟刪除日。
final DateTime _seedInstant = DateTime.utc(2026, 1, 1, 8, 0);
final DateTime _purgeTime = DateTime.utc(2026, 3, 15, 8, 0);
final DateTime _t31Time = _purgeTime.subtract(const Duration(days: 31));
final DateTime _t29Time = _purgeTime.subtract(const Duration(days: 29));
final int _t31Millis = _t31Time.millisecondsSinceEpoch;
final int _t29Millis = _t29Time.millisecondsSinceEpoch;
final int _cutoffMillis = _purgeTime
    .subtract(const Duration(days: 30))
    .millisecondsSinceEpoch;

/// `_softState` 的封閉表集合；identifiers 沒有 delete_batch_id 欄位，
/// 查詢時以 NULL 補位（見 [_softState]）。
enum SoftStateTable { nodes, items, itemLots, media, identifiers }

extension _SoftStateTableName on SoftStateTable {
  String get tableName => switch (this) {
    SoftStateTable.nodes => 'nodes',
    SoftStateTable.items => 'items',
    SoftStateTable.itemLots => 'item_lots',
    SoftStateTable.media => 'media',
    SoftStateTable.identifiers => 'identifiers',
  };
}

/// TC-DB-03 的樹狀結構與資料：
/// 空間A → 箱子B → 內盒D →（i1：兩筆 lots）、最底層E →（i2：一筆 media）；
/// i3 放在空間A之下（不受刪除 B 影響的對照組）。
/// identifiers：NODE → 內盒D、ITEM → i1。
Future<void> _seedTree(AppDatabase db) async {
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)'
    " VALUES ('A', NULL, '空間A', 'SPACE', 'CUSTOM', '/A/', ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)'
    " VALUES ('B', 'A', '箱子B', 'CONTAINER', 'CUSTOM', '/A/B/', ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)'
    " VALUES ('D', 'B', '內盒D', 'CONTAINER', 'CUSTOM', '/A/B/D/', ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, material_path, updated_at)'
    " VALUES ('E', 'D', '最底層E', 'CONTAINER', 'CUSTOM', '/A/B/D/E/', ?)",
    [_seedTime],
  );
  await db.customStatement(
    "INSERT INTO items (id, node_id, name, updated_at) VALUES ('i1', 'D', '相簿', ?)",
    [_seedTime],
  );
  await db.customStatement(
    "INSERT INTO items (id, node_id, name, updated_at) VALUES ('i2', 'E', '手電筒', ?)",
    [_seedTime],
  );
  await db.customStatement(
    "INSERT INTO items (id, node_id, name, updated_at) VALUES ('i3', 'A', '雨傘', ?)",
    [_seedTime],
  );
  await db.customStatement(
    "INSERT INTO item_lots (id, item_id, quantity, updated_at)"
    " VALUES ('lot1', 'i1', 1, ?)",
    [_seedTime],
  );
  await db.customStatement(
    "INSERT INTO item_lots (id, item_id, quantity, updated_at)"
    " VALUES ('lot2', 'i1', 2, ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO media (id, item_id, file_path, media_type, created_at, updated_at)'
    " VALUES ('m1', 'i2', 'photos/torch.jpg', 'IMAGE', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)'
    " VALUES ('tag-D', 'NODE', 'D', 'QR', 'MYHOME-D', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO identifiers (id, target_type, target_id, kind, code_value, created_at, updated_at)'
    " VALUES ('tag-i1', 'ITEM', 'i1', 'NFC_UID', 'MYHOME-I1', ?, ?)",
    [_seedTime, _seedTime],
  );
  await rebuildItemsFts(db);
}

/// 讀取單表全部列的 (id, deleted_at, delete_batch_id, updated_at) 四元組，
/// 依 id 排序。identifiers 沒有 delete_batch_id 欄位，該分量固定為 null。
Future<Map<String, (int?, String?, int)>> _softState(
  AppDatabase db,
  SoftStateTable table,
) async {
  final select = table == SoftStateTable.identifiers
      ? 'SELECT id, deleted_at, NULL AS delete_batch_id, updated_at '
            'FROM identifiers ORDER BY id'
      : 'SELECT id, deleted_at, delete_batch_id, updated_at '
            'FROM ${table.tableName} ORDER BY id';
  final rows = await db.customSelect(select).get();
  return {
    for (final row in rows)
      row.read<String>('id'): (
        row.readNullable<int>('deleted_at'),
        row.readNullable<String>('delete_batch_id'),
        row.read<int>('updated_at'),
      ),
  };
}

Future<List<String>> _ftsItemIds(AppDatabase db) async {
  final rows = await db
      .customSelect('SELECT item_id FROM items_fts ORDER BY item_id')
      .get();
  return rows.map((row) => row.read<String>('item_id')).toList();
}

Future<String?> _ftsLocation(AppDatabase db, String itemId) async {
  final rows = await db
      .customSelect(
        'SELECT location_path FROM items_fts WHERE item_id = ?',
        variables: [drift.Variable.withString(itemId)],
      )
      .get();
  if (rows.isEmpty) {
    return null;
  }
  return rows.single.read<String>('location_path');
}

/// identifiers 的 (id, deleted_at, updated_at)，依 id 排序。
Future<Map<String, (int?, int)>> _identifierState(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT id, deleted_at, updated_at FROM identifiers ORDER BY id',
      )
      .get();
  return {
    for (final row in rows)
      row.read<String>('id'): (
        row.readNullable<int>('deleted_at'),
        row.read<int>('updated_at'),
      ),
  };
}

Future<List<(String, String, String?)>> _logs(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT item_id, action_type, note FROM inventory_logs '
        'ORDER BY item_id, created_at',
      )
      .get();
  return [
    for (final row in rows)
      (
        row.read<String>('item_id'),
        row.read<String>('action_type'),
        row.readNullable<String>('note'),
      ),
  ];
}

/// TC-BKP-02 的清理場景：
/// * A（空間，作用中）→ C1（背景圖 backgrounds/c1.jpg）→ C2；
/// * I1（A 下，含 lot-I1、m-I1、itag-I1、identifier id-I1）；
/// * I2（A 下，含 m-I2）於 T−29 軟刪除；
/// * I_live（A 下，含 m-live、itag-live、於 T−31 單獨軟刪除的 id-live-early）；
/// * I3（C2 下，含 m-I3）隨 C1 子樹於 T−31 軟刪除。
Future<void> _seedPurgeScenario(AppDatabase db) async {
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
    "material_path, updated_at) VALUES ('A', NULL, '空間A', 'SPACE', 'CUSTOM', '/A/', ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
    'material_path, background_image_path, updated_at) '
    "VALUES ('C1', 'A', '整理箱C1', 'CONTAINER', 'CUSTOM', '/A/C1/', "
    "'backgrounds/c1.jpg', ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
    "material_path, updated_at) VALUES ('C2', 'C1', '內盒C2', 'CONTAINER', "
    "'CUSTOM', '/A/C1/C2/', ?)",
    [_seedTime],
  );
  for (final (id, nodeId, name) in [
    ('I1', 'A', '鮮奶'),
    ('I2', 'A', '手電筒'),
    ('I_live', 'A', '雨傘'),
    ('I3', 'C2', '相簿'),
  ]) {
    await db.customStatement(
      'INSERT INTO items (id, node_id, name, updated_at) VALUES (?, ?, ?, ?)',
      [id, nodeId, name, _seedTime],
    );
  }
  await db.customStatement(
    'INSERT INTO item_lots (id, item_id, quantity, updated_at) '
    "VALUES ('lot-I1', 'I1', 1, ?)",
    [_seedTime],
  );
  await db.customStatement(
    'INSERT INTO media (id, item_id, file_path, thumb_path, media_type, '
    "created_at, updated_at) VALUES ('m-I1', 'I1', 'photos/i1.jpg', "
    "'thumbs/i1_s.jpg', 'IMAGE', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO media (id, item_id, file_path, media_type, created_at, '
    "updated_at) VALUES ('m-I2', 'I2', 'photos/i2.jpg', 'IMAGE', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO media (id, item_id, file_path, media_type, created_at, '
    "updated_at) VALUES ('m-live', 'I_live', 'photos/live.jpg', 'IMAGE', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO media (id, item_id, file_path, media_type, created_at, '
    "updated_at) VALUES ('m-I3', 'I3', 'photos/i3.jpg', 'IMAGE', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO tags (id, name, updated_at) VALUES (?, ?, ?)',
    ['T1', '生鮮', _seedTime],
  );
  await db.customStatement(
    'INSERT INTO item_tags (item_id, tag_id, updated_at) VALUES (?, ?, ?)',
    ['I1', 'T1', _seedTime],
  );
  await db.customStatement(
    'INSERT INTO item_tags (item_id, tag_id, updated_at) VALUES (?, ?, ?)',
    ['I_live', 'T1', _seedTime],
  );
  await db.customStatement(
    'INSERT INTO identifiers (id, target_type, target_id, kind, code_value, '
    "created_at, updated_at) VALUES ('id-I1', 'ITEM', 'I1', 'QR', "
    "'MYHOME-I1', ?, ?)",
    [_seedTime, _seedTime],
  );
  await db.customStatement(
    'INSERT INTO identifiers (id, target_type, target_id, kind, code_value, '
    "created_at, updated_at) VALUES ('id-live-early', 'ITEM', 'I_live', "
    "'QR', 'MYHOME-LIVE', ?, ?)",
    [_seedTime, _seedTime],
  );
  await rebuildItemsFts(db);
}

/// 讀取單一資料表的全部 id，排序後回傳（用於確認硬刪結果）。
Future<List<String>> _ids(AppDatabase db, String tableName) async {
  final rows = await db
      .customSelect('SELECT id FROM $tableName ORDER BY id')
      .get();
  return rows.map((row) => row.read<String>('id')).toList();
}

/// item_tags 的 (item_id/tag_id → (deleted_at, updated_at))，無 id 欄位，
/// 以組合鍵字串為索引。
Future<Map<String, (int?, int)>> _itemTagState(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT item_id, tag_id, deleted_at, updated_at FROM item_tags '
        'ORDER BY item_id, tag_id',
      )
      .get();
  return {
    for (final row in rows)
      '${row.read<String>('item_id')}/${row.read<String>('tag_id')}': (
        row.readNullable<int>('deleted_at'),
        row.read<int>('updated_at'),
      ),
  };
}

/// tags 的 (id → (deleted_at, updated_at))。
Future<Map<String, (int?, int)>> _tagState(AppDatabase db) async {
  final rows = await db
      .customSelect('SELECT id, deleted_at, updated_at FROM tags ORDER BY id')
      .get();
  return {
    for (final row in rows)
      row.read<String>('id'): (
        row.readNullable<int>('deleted_at'),
        row.read<int>('updated_at'),
      ),
  };
}

/// 全部軟刪除表＋tags／item_tags＋FTS＋logs 的完整快照，
/// 用於「DB 完全不變」斷言。
Future<Map<String, Object>> _fullState(AppDatabase db) async {
  return {
    'nodes': await _softState(db, SoftStateTable.nodes),
    'items': await _softState(db, SoftStateTable.items),
    'lots': await _softState(db, SoftStateTable.itemLots),
    'media': await _softState(db, SoftStateTable.media),
    'identifiers': await _identifierState(db),
    'tags': await _tagState(db),
    'item_tags': await _itemTagState(db),
    'fts': await _ftsItemIds(db),
    'logs': await _logs(db),
  };
}

void main() {
  group('TC-DB-03：softDeleteSubtree 與 restoreBatch', () {
    test('softDeleteSubtree(B) 將子樹全部標記同一批次與 updated_at，FTS 移除、對照組不動、寫入 SOFT_DELETE 紀錄', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));

      final result = await repo.softDeleteSubtree('B');

      expect(result.batchId, isNotEmpty);
      expect(result.deletedAt, _deleteMillis);
      expect(result.nodeCount, 3);
      expect(result.itemCount, 2);

      // nodes：B/D/E 同批次同時間戳；A 完全不動。
      final nodeState = await _softState(db, SoftStateTable.nodes);
      expect(nodeState['A'], (null, null, _seedTime));
      expect(nodeState['B'], (_deleteMillis, result.batchId, _deleteMillis));
      expect(nodeState['D'], (_deleteMillis, result.batchId, _deleteMillis));
      expect(nodeState['E'], (_deleteMillis, result.batchId, _deleteMillis));

      // items：i1/i2 同批次；i3（空間A下）不動。
      final itemState = await _softState(db, SoftStateTable.items);
      expect(itemState['i1'], (_deleteMillis, result.batchId, _deleteMillis));
      expect(itemState['i2'], (_deleteMillis, result.batchId, _deleteMillis));
      expect(itemState['i3'], (null, null, _seedTime));

      // lots 與 media 同批次同時間戳。
      final lotState = await _softState(db, SoftStateTable.itemLots);
      expect(lotState['lot1'], (_deleteMillis, result.batchId, _deleteMillis));
      expect(lotState['lot2'], (_deleteMillis, result.batchId, _deleteMillis));
      final mediaState = await _softState(db, SoftStateTable.media);
      expect(mediaState['m1'], (_deleteMillis, result.batchId, _deleteMillis));

      // identifiers 沒有 delete_batch_id，但 deleted_at 與 updated_at 都要設。
      final identifierState = await _identifierState(db);
      expect(identifierState['tag-D'], (_deleteMillis, _deleteMillis));
      expect(identifierState['tag-i1'], (_deleteMillis, _deleteMillis));

      // FTS：i1/i2 消失，i3 仍在。
      expect(await _ftsItemIds(db), ['i3']);

      // 每個受影響 item 一筆 SOFT_DELETE log，note 記 batch:<uuid>。
      final logs = await _logs(db);
      expect(logs, hasLength(2));
      expect(
        logs.map((log) => (log.$1, log.$2)),
        unorderedEquals([('i1', 'SOFT_DELETE'), ('i2', 'SOFT_DELETE')]),
      );
      for (final log in logs) {
        expect(log.$3, 'batch:${result.batchId}');
      }
    });

    test('restoreBatch(batchId) 全數還原：identifiers 恢復、五表 updated_at 更新、FTS 重建、寫入 RESTORE 紀錄', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      final deleteRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_deleteTime),
      );
      final deleted = await deleteRepo.softDeleteSubtree('B');

      final restoreRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_restoreTime),
      );
      final restored = await restoreRepo.restoreBatch(deleted.batchId);

      expect(restored.nodeCount, 3);
      expect(restored.itemCount, 2);

      // nodes：B/D/E 還原且 updated_at 蓋上還原時間；A 不動。
      final nodeState = await _softState(db, SoftStateTable.nodes);
      expect(nodeState['A'], (null, null, _seedTime));
      expect(nodeState['B'], (null, null, _restoreMillis));
      expect(nodeState['D'], (null, null, _restoreMillis));
      expect(nodeState['E'], (null, null, _restoreMillis));

      // items / lots / media 還原且 updated_at 一併更新。
      final itemState = await _softState(db, SoftStateTable.items);
      expect(itemState['i1'], (null, null, _restoreMillis));
      expect(itemState['i2'], (null, null, _restoreMillis));
      final lotState = await _softState(db, SoftStateTable.itemLots);
      expect(lotState['lot1'], (null, null, _restoreMillis));
      expect(lotState['lot2'], (null, null, _restoreMillis));
      final mediaState = await _softState(db, SoftStateTable.media);
      expect(mediaState['m1'], (null, null, _restoreMillis));

      // identifiers 恢復作用中且 updated_at 蓋上還原時間。
      final identifierState = await _identifierState(db);
      expect(identifierState['tag-D'], (null, _restoreMillis));
      expect(identifierState['tag-i1'], (null, _restoreMillis));

      // FTS 以正確麵包屑重建，i3 全程不受影響。
      expect(await _ftsItemIds(db), unorderedEquals(['i1', 'i2', 'i3']));
      expect(await _ftsLocation(db, 'i1'), '空間A / 箱子B / 內盒D');
      expect(await _ftsLocation(db, 'i2'), '空間A / 箱子B / 內盒D / 最底層E');
      expect(await _ftsLocation(db, 'i3'), '空間A');

      // 每個 item 一筆 RESTORE log。
      final logs = await _logs(db);
      expect(logs, hasLength(4));
      expect(
        logs.where((log) => log.$2 == 'RESTORE').map((log) => log.$1),
        unorderedEquals(['i1', 'i2']),
      );
      expect(
        logs
            .where((log) => log.$2 == 'RESTORE')
            .every((log) => log.$3 == 'batch:${deleted.batchId}'),
        isTrue,
      );
    });

    test('restoreBatch 對不存在的批次拋出 EntityNotFoundException', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));

      await expectLater(
        repo.restoreBatch('no-such-batch'),
        throwsA(
          isA<EntityNotFoundException>()
              .having((error) => error.entityType, 'entityType', 'DeleteBatch')
              .having((error) => error.id, 'id', 'no-such-batch'),
        ),
      );
    });
  });

  group('softDeleteSubtree 邊界', () {
    test('子樹內先前已軟刪除的 item 保有原 batchId 與原 deleted_at，且不被還原', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // i2 在更早的時間已被軟刪除（模擬另一批刪除）。
      await db.customStatement(
        "UPDATE items SET deleted_at = 111, delete_batch_id = 'old-batch'"
        " WHERE id = 'i2'",
      );
      await rebuildItemsFts(db);

      final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));
      final result = await repo.softDeleteSubtree('B');

      // 只有作用中的 i1 被標記；先前已刪除的 i2 不計入。
      expect(result.itemCount, 1);
      expect(result.nodeCount, 3);

      final itemState = await _softState(db, SoftStateTable.items);
      expect(itemState['i2'], (111, 'old-batch', _seedTime));
      expect(itemState['i1'], (_deleteMillis, result.batchId, _deleteMillis));

      // 還原新批次不會動到 i2 的舊批次。
      final restoreRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_restoreTime),
      );
      final restored = await restoreRepo.restoreBatch(result.batchId);
      expect(restored.itemCount, 1);

      final itemStateAfter = await _softState(db, SoftStateTable.items);
      expect(itemStateAfter['i2'], (111, 'old-batch', _seedTime));
      expect(itemStateAfter['i1'], (null, null, _restoreMillis));
      // i2 不會被重建進 FTS。
      expect(await _ftsItemIds(db), unorderedEquals(['i1', 'i3']));
    });

    test('軟刪除整個 SPACE（根層）可行，還原後全部復原', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));

      final result = await repo.softDeleteSubtree('A');
      expect(result.nodeCount, 4);
      expect(result.itemCount, 3);

      final nodeState = await _softState(db, SoftStateTable.nodes);
      expect(
        nodeState.values.where((state) => state.$2 == result.batchId),
        hasLength(4),
      );
      final itemState = await _softState(db, SoftStateTable.items);
      expect(
        itemState.values.where((state) => state.$2 == result.batchId),
        hasLength(3),
      );
      expect(await _ftsItemIds(db), isEmpty);

      final restoreRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_restoreTime),
      );
      final restored = await restoreRepo.restoreBatch(result.batchId);
      expect(restored.nodeCount, 4);
      expect(restored.itemCount, 3);
      expect(await _ftsItemIds(db), unorderedEquals(['i1', 'i2', 'i3']));
      final nodeStateAfter = await _softState(db, SoftStateTable.nodes);
      expect(
        nodeStateAfter.values.every(
          (state) => state.$1 == null && state.$2 == null,
        ),
        isTrue,
      );
    });

    test('節點不存在或已軟刪除時拋出 EntityNotFoundException', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));

      await expectLater(
        repo.softDeleteSubtree('ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );

      await repo.softDeleteSubtree('B');
      await expectLater(
        repo.softDeleteSubtree('B'),
        throwsA(isA<EntityNotFoundException>()),
      );
    });
  });

  group('softDeleteItem', () {
    test(
      'item、lots、media、identifiers（ITEM）同批標記；SOFT_DELETE log；FTS 消失；無關資料不動',
      () async {
        final db = createTestDatabase();
        await _seedTree(db);
        final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));

        final result = await repo.softDeleteItem('i1');

        expect(result.batchId, isNotEmpty);
        expect(result.deletedAt, _deleteMillis);
        expect(result.nodeCount, 0);
        expect(result.itemCount, 1);

        // item 同批標記；i2/i3 不動。
        final itemState = await _softState(db, SoftStateTable.items);
        expect(itemState['i1'], (_deleteMillis, result.batchId, _deleteMillis));
        expect(itemState['i2'], (null, null, _seedTime));
        expect(itemState['i3'], (null, null, _seedTime));

        // i1 的作用中 lots 同批標記。
        final lotState = await _softState(db, SoftStateTable.itemLots);
        expect(lotState['lot1'], (
          _deleteMillis,
          result.batchId,
          _deleteMillis,
        ));
        expect(lotState['lot2'], (
          _deleteMillis,
          result.batchId,
          _deleteMillis,
        ));

        // 節點與 i2 的 media 完全不動。
        final nodeState = await _softState(db, SoftStateTable.nodes);
        expect(nodeState['B'], (null, null, _seedTime));
        expect(nodeState['D'], (null, null, _seedTime));
        final mediaState = await _softState(db, SoftStateTable.media);
        expect(mediaState['m1'], (null, null, _seedTime));

        // identifiers：ITEM → i1 標記；NODE → D 不受影響。
        final identifierState = await _identifierState(db);
        expect(identifierState['tag-i1'], (_deleteMillis, _deleteMillis));
        expect(identifierState['tag-D'], (null, _seedTime));

        // FTS：i1 由 trigger 移除，其餘仍在。
        expect(await _ftsItemIds(db), unorderedEquals(['i2', 'i3']));

        // 一筆 SOFT_DELETE log，note 記 batch:<uuid>。
        final logs = await _logs(db);
        expect(logs, hasLength(1));
        expect(logs.single.$1, 'i1');
        expect(logs.single.$2, 'SOFT_DELETE');
        expect(logs.single.$3, 'batch:${result.batchId}');
      },
    );

    test('softDeleteItem 對不存在或已軟刪除 item 拋 EntityNotFoundException', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(_deleteTime));

      await expectLater(
        repo.softDeleteItem('ghost'),
        throwsA(
          isA<EntityNotFoundException>()
              .having((error) => error.entityType, 'entityType', 'Item')
              .having((error) => error.id, 'id', 'ghost'),
        ),
      );

      await repo.softDeleteItem('i1');
      await expectLater(
        repo.softDeleteItem('i1'),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test('不同時間戳單獨軟刪除的 identifier 於整批還原後維持已刪除', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // 第二個 identifier 在更早時間戳（500）被「單獨」軟刪除。
      await db.customStatement(
        'INSERT INTO identifiers (id, target_type, target_id, kind, '
        'code_value, created_at, updated_at, deleted_at) '
        "VALUES ('tag-i1-early', 'ITEM', 'i1', 'QR', 'MYHOME-I1-EARLY', "
        '?, ?, ?)',
        [_seedTime, 500, 500],
      );

      final deleteRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_deleteTime),
      );
      final deleted = await deleteRepo.softDeleteSubtree('D');
      final restoreRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_restoreTime),
      );
      await restoreRepo.restoreBatch(deleted.batchId);

      final identifierState = await _identifierState(db);
      // 批次內標記（deleted_at == 批次時間戳）的 tag-i1 被還原。
      expect(identifierState['tag-i1'], (null, _restoreMillis));
      // 更早單獨刪除的 tag-i1-early 不被誤還原：維持 500。
      expect(identifierState['tag-i1-early'], (500, 500));
      // i1 本身已還原為作用中。
      final itemState = await _softState(db, SoftStateTable.items);
      expect(itemState['i1'], (null, null, _restoreMillis));
    });
  });

  group('purgeExpired（TC-BKP-02 DB 部分）', () {
    test('T−31 刪除的 I1（含 lot/media/tag/identifier）與 C1 子樹硬刪；T−29 的 I2 與對照組完好；log 保留', () async {
      final db = createTestDatabase();
      await _seedPurgeScenario(db);
      final repo31 = DriftTrashRepository(db, clock: FixedClock(_t31Time));
      await repo31.softDeleteItem('I1');
      await repo31.softDeleteSubtree('C1');
      // 對照組：一個於 T−31 單獨軟刪除（非隨物品整批）的 identifier。
      await db.customStatement(
        'UPDATE identifiers SET deleted_at = ?, updated_at = ? '
        "WHERE id = 'id-live-early'",
        [_t31Millis, _t31Millis],
      );
      final repo29 = DriftTrashRepository(db, clock: FixedClock(_t29Time));
      await repo29.softDeleteItem('I2');

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      final result = await repo.purgeExpired();

      expect(result.cutoff, _cutoffMillis);
      expect(result.purgedNodes, 2); // C2（葉）→ C1
      expect(result.purgedItems, 2); // I1、I3
      expect(result.purgedLots, 1); // lot-I1
      expect(result.purgedMedia, 2); // m-I1、m-I3
      expect(result.purgedItemTags, 1); // itag-I1
      expect(result.purgedIdentifiers, 2); // id-I1 + id-live-early
      expect(result.removedFtsRows, 0); // trigger 已在軟刪時移除
      expect(result.relativePaths, [
        'backgrounds/c1.jpg',
        'photos/i1.jpg',
        'photos/i3.jpg',
        'thumbs/i1_s.jpg',
      ]);

      // C1/C2 由葉到根硬刪，A 保留。
      final nodeIds = await _ids(db, 'nodes');
      expect(nodeIds, ['A']);

      // I1/I3 硬刪；I2 與 I_live 保留。
      final itemIds = await _ids(db, 'items');
      expect(itemIds.toSet(), {'I2', 'I_live'});
      expect(await _ids(db, 'item_lots'), isEmpty);
      expect((await _ids(db, 'media')).toSet(), {'m-I2', 'm-live'});
      expect(await _ids(db, 'identifiers'), isEmpty);

      // I2 與其 media 仍是「T−29 軟刪除」狀態（未滿 30 天，未清除）。
      final itemState = await _softState(db, SoftStateTable.items);
      expect(itemState['I2']!.$1, _t29Millis);
      final mediaState = await _softState(db, SoftStateTable.media);
      expect(mediaState['m-I2']!.$1, _t29Millis);
      // I_live 完好（作用中）。
      expect(itemState['I_live']!.$1, isNull);

      // item_tags：itag-I1 已刪，itag-live 保留。
      final tagRows = await db
          .customSelect('SELECT item_id FROM item_tags')
          .get();
      expect(tagRows.map((row) => row.read<String>('item_id')), ['I_live']);

      // inventory_logs 保留稽核軌跡：I1 的 SOFT_DELETE 紀錄仍在。
      final logs = await _logs(db);
      expect(
        logs.where((log) => log.$1 == 'I1' && log.$2 == 'SOFT_DELETE'),
        isNotEmpty,
      );
      expect(logs, hasLength(3));

      // FTS 無已清除 item。
      expect(await _ftsItemIds(db), ['I_live']);
    });

    test('purge 清除已刪除 item 的殘留 FTS 列（removedFtsRows 計數正確）', () async {
      final db = createTestDatabase();
      final nodes = DriftNodeRepository(db, clock: FixedClock(_seedInstant));
      final items = DriftItemRepository(db, clock: FixedClock(_seedInstant));
      final space = await nodes.createSpace('客廳', TemplateType.collection);
      final item = await items.createItem(nodeId: space.id, name: '防水相機');

      final repo31 = DriftTrashRepository(db, clock: FixedClock(_t31Time));
      await repo31.softDeleteItem(item.id);
      // 模擬索引漂移：塞回一筆已刪除 item 的 FTS 列。
      await db.customStatement(
        'INSERT INTO items_fts (item_id, name, notes, tag_names, location_path) '
        "VALUES (?, '防水相機', '', '', '')",
        [item.id],
      );
      expect(await _ftsItemIds(db), [item.id]);

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      final result = await repo.purgeExpired();

      expect(result.purgedItems, 1);
      expect(result.removedFtsRows, 1);
      expect(await _ftsItemIds(db), isEmpty);
    });

    test('deleted_at 恰等於 cutoff（滿 30 天整）的資料不被清除', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // i1 於「剛好滿 30 天」的時刻被軟刪除：deleted_at == cutoff，
      // 清除條件為嚴格小於（<），故不得清除。
      final repoCutoff = DriftTrashRepository(
        db,
        clock: FixedClock(_purgeTime.subtract(const Duration(days: 30))),
      );
      await repoCutoff.softDeleteItem('i1');
      final before = await _fullState(db);

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      final result = await repo.purgeExpired();

      expect(result.purgedNodes, 0);
      expect(result.purgedItems, 0);
      expect(result.purgedLots, 0);
      expect(result.purgedMedia, 0);
      expect(result.purgedItemTags, 0);
      expect(result.purgedIdentifiers, 0);
      expect(result.removedFtsRows, 0);
      expect(result.relativePaths, isEmpty);
      expect(await _fullState(db), before);
    });

    test('兩筆 media 共用同一路徑時，relativePaths 去重', () async {
      final db = createTestDatabase();
      await db.customStatement(
        'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
        "material_path, updated_at) VALUES ('A', NULL, '空間A', 'SPACE', "
        "'CUSTOM', '/A/', ?)",
        [_seedTime],
      );
      for (final id in ['ia', 'ib']) {
        await db.customStatement(
          'INSERT INTO items (id, node_id, name, updated_at) '
          "VALUES (?, 'A', '相機', ?)",
          [id, _seedTime],
        );
      }
      // 兩筆 media 指向同一 file_path，thumb 各異。
      await db.customStatement(
        'INSERT INTO media (id, item_id, file_path, thumb_path, media_type, '
        "created_at, updated_at) VALUES ('m-a', 'ia', 'photos/shared.jpg', "
        "'thumbs/a.jpg', 'IMAGE', ?, ?)",
        [_seedTime, _seedTime],
      );
      await db.customStatement(
        'INSERT INTO media (id, item_id, file_path, thumb_path, media_type, '
        "created_at, updated_at) VALUES ('m-b', 'ib', 'photos/shared.jpg', "
        "'thumbs/b.jpg', 'IMAGE', ?, ?)",
        [_seedTime, _seedTime],
      );
      final repo31 = DriftTrashRepository(db, clock: FixedClock(_t31Time));
      await repo31.softDeleteItem('ia');
      await repo31.softDeleteItem('ib');

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      final result = await repo.purgeExpired();

      expect(result.purgedMedia, 2); // 兩列都刪
      // 'photos/shared.jpg' 只出現一次。
      expect(result.relativePaths, [
        'photos/shared.jpg',
        'thumbs/a.jpg',
        'thumbs/b.jpg',
      ]);
    });

    test("target_type='NODE' 且目標節點被清除的 identifier 一併清除", () async {
      final db = createTestDatabase();
      await db.customStatement(
        'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
        "material_path, updated_at) VALUES ('X', NULL, '過期空間X', 'SPACE', "
        "'CUSTOM', '/X/', ?)",
        [_seedTime],
      );
      // 作用中（未軟刪除）的 identifier 指向節點 X。
      await db.customStatement(
        'INSERT INTO identifiers (id, target_type, target_id, kind, '
        "code_value, created_at, updated_at) VALUES ('id-nodeX', 'NODE', "
        "'X', 'QR', 'MYHOME-X', ?, ?)",
        [_seedTime, _seedTime],
      );
      // 節點 X 於 31 天前被軟刪除（identifier 本身保持作用中）。
      await db.customStatement(
        'UPDATE nodes SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [_t31Millis, _t31Millis, 'X'],
      );

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      final result = await repo.purgeExpired();

      expect(result.purgedNodes, 1);
      expect(result.purgedItems, 0);
      // identifier 隨目標節點一併清除（target ∈ nodeSet，不限自身狀態）。
      expect(result.purgedIdentifiers, 1);
      expect(await _ids(db, 'identifiers'), isEmpty);
      expect(await _ids(db, 'nodes'), isEmpty);
    });
  });

  group('purgeExpired 安全政策', () {
    test('過期父節點下仍有作用中子節點 → 拋 StateError 且 DB 完全不變（交易回滾）', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // 直接 SQL 製造不一致：僅 B 於 31 天前軟刪除，子樹 D/E 仍作用中。
      await db.customStatement(
        'UPDATE nodes SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [_t31Millis, _t31Millis, 'B'],
      );
      final before = await _fullState(db);

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      await expectLater(
        repo.purgeExpired(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('作用中或刪除未滿'),
          ),
        ),
      );

      expect(await _fullState(db), before);
    });

    test('子孫已刪除但未滿 30 天 → 拋 StateError 且 DB 完全不變', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // B、D 於 31 天前刪除；最底層 E 僅於 29 天前刪除（未滿 30 天）。
      await db.customStatement(
        'UPDATE nodes SET deleted_at = ?, updated_at = ? WHERE id IN (?, ?)',
        [_t31Millis, _t31Millis, 'B', 'D'],
      );
      await db.customStatement(
        'UPDATE nodes SET deleted_at = ?, updated_at = ? WHERE id = ?',
        [_t29Millis, _t29Millis, 'E'],
      );
      final before = await _fullState(db);

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      await expectLater(
        repo.purgeExpired(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('作用中或刪除未滿'),
          ),
        ),
      );

      expect(await _fullState(db), before);
    });

    test('過期節點下仍有作用中物品（子孫節點皆已過期）→ 拋 StateError 且 DB 完全不變', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // B/D/E 皆於 31 天前軟刪除，但其下的 i1、i2 仍作用中。
      await db.customStatement(
        'UPDATE nodes SET deleted_at = ?, updated_at = ? '
        "WHERE id IN ('B', 'D', 'E')",
        [_t31Millis, _t31Millis],
      );
      final before = await _fullState(db);

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      await expectLater(
        repo.purgeExpired(),
        throwsA(
          isA<StateError>().having(
            (StateError error) => error.message,
            'message',
            contains('過期節點下存在作用中或刪除未滿'),
          ),
        ),
      );

      expect(await _fullState(db), before);
    });

    test('無任何過期資料 → 回傳全零、relativePaths 空且不更動任何列', () async {
      final db = createTestDatabase();
      await _seedTree(db);
      // 29 天前軟刪除的 i1 尚未過期，不得清除。
      final repo29 = DriftTrashRepository(db, clock: FixedClock(_t29Time));
      await repo29.softDeleteItem('i1');
      final before = await _fullState(db);

      final repo = DriftTrashRepository(db, clock: FixedClock(_purgeTime));
      final result = await repo.purgeExpired();

      expect(result.cutoff, _cutoffMillis);
      expect(result.purgedNodes, 0);
      expect(result.purgedItems, 0);
      expect(result.purgedLots, 0);
      expect(result.purgedMedia, 0);
      expect(result.purgedItemTags, 0);
      expect(result.purgedIdentifiers, 0);
      expect(result.removedFtsRows, 0);
      expect(result.relativePaths, isEmpty);
      expect(await _fullState(db), before);
    });
  });

  group('watchDeletedBatches（最近刪除批次清單）', () {
    // ASCII 名稱的樹，便於以固定順序斷言 sampleNames：
    // Home → Box（Apple、Banana）、Shelf（Cherry、Durian、Eggplant、Fig）、
    //         Empty（無物品）；另有 Root 直屬物品 Zucchini。
    Future<void> seedNamedTree(AppDatabase db) async {
      Future<void> node(String id, String name, String? parentId) {
        return db.customStatement(
          'INSERT INTO nodes (id, parent_id, name, node_type, template_type, '
          'material_path, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          <Object?>[
            id,
            parentId,
            name,
            parentId == null ? 'SPACE' : 'CONTAINER',
            'CUSTOM',
            parentId == null ? '/$id/' : '/$parentId/$id/',
            _seedTime,
          ],
        );
      }

      Future<void> item(String id, String nodeId, String name) {
        return db.customStatement(
          'INSERT INTO items (id, node_id, name, updated_at) '
          'VALUES (?, ?, ?, ?)',
          <Object?>[id, nodeId, name, _seedTime],
        );
      }

      await node('home', 'Home', null);
      await node('box', 'Box', 'home');
      await node('shelf', 'Shelf', 'home');
      await node('empty', 'Empty', 'home');
      await item('apple', 'box', 'Apple');
      await item('banana', 'box', 'Banana');
      await item('cherry', 'shelf', 'Cherry');
      await item('durian', 'shelf', 'Durian');
      await item('eggplant', 'shelf', 'Eggplant');
      await item('fig', 'shelf', 'Fig');
      await item('zucchini', 'home', 'Zucchini');
    }

    final DateTime t0 = DateTime.utc(2026, 2, 1, 9, 0);
    final DateTime t1 = DateTime.utc(2026, 2, 3, 9, 0);
    final DateTime t2 = DateTime.utc(2026, 2, 5, 9, 0);
    final DateTime t3 = DateTime.utc(2026, 2, 7, 9, 0);

    test('以 delete_batch_id 分組：節點數／物品數正確、deleted_at 為批次時間、依刪除時間新→舊', () async {
      final db = createTestDatabase();
      await seedNamedTree(db);
      // 四個批次，刪除時間 T0 < T1 < T2 < T3。
      final batch0 = await DriftTrashRepository(
        db,
        clock: FixedClock(t0),
      ).softDeleteSubtree('empty'); // 僅節點
      final batch1 = await DriftTrashRepository(
        db,
        clock: FixedClock(t1),
      ).softDeleteSubtree('box');
      final batch2 = await DriftTrashRepository(
        db,
        clock: FixedClock(t2),
      ).softDeleteSubtree('shelf');
      final batch3 = await DriftTrashRepository(
        db,
        clock: FixedClock(t3),
      ).softDeleteItem('zucchini');
      final repo = DriftTrashRepository(db, clock: FixedClock(t3));

      final List<DeletedBatchInfo> batches = await repo
          .watchDeletedBatches()
          .first;

      expect(batches.map((DeletedBatchInfo b) => b.batchId).toList(), [
        batch3.batchId, // T3：單一物品
        batch2.batchId, // T2
        batch1.batchId, // T1
        batch0.batchId, // T0：僅節點
      ]);
      final DeletedBatchInfo single = batches[0];
      expect(single.nodeCount, 0);
      expect(single.itemCount, 1);
      expect(single.sampleNames, ['Zucchini']);
      final DeletedBatchInfo shelf = batches[1];
      expect(shelf.nodeCount, 1);
      expect(shelf.itemCount, 4);
      expect(shelf.deletedAt, t2);
      final DeletedBatchInfo box = batches[2];
      expect(box.nodeCount, 1);
      expect(box.itemCount, 2);
      expect(box.deletedAt, t1);
      final DeletedBatchInfo emptyOnly = batches[3];
      expect(emptyOnly.nodeCount, 1);
      expect(emptyOnly.itemCount, 0);
      expect(emptyOnly.deletedAt, t0);
    });

    test('sampleNames：先節點名再物品名、各依名稱排序、上限 5 個', () async {
      final db = createTestDatabase();
      await seedNamedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(t1));
      await repo.softDeleteSubtree('home');

      final DeletedBatchInfo batch =
          (await repo.watchDeletedBatches().first).single;

      // 4 個節點（Box、Empty、Home、Shelf）＋ 7 件物品（含 Home 直屬的
      // Zucchini），只取前 5 個：節點名依名稱排序優先，其後才是物品名。
      expect(batch.nodeCount, 4);
      expect(batch.itemCount, 7);
      expect(batch.sampleNames, ['Box', 'Empty', 'Home', 'Shelf', 'Apple']);
      expect(batch.sampleNames, hasLength(DeletedBatchInfo.maxSampleNames));
    });

    test('僅含節點的批次（子樹無物品）也會列出，sampleNames 為節點名', () async {
      final db = createTestDatabase();
      await seedNamedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(t0));
      final deleted = await repo.softDeleteSubtree('empty');

      final List<DeletedBatchInfo> batches = await repo
          .watchDeletedBatches()
          .first;

      expect(batches, hasLength(1));
      final DeletedBatchInfo batch = batches.single;
      expect(batch.batchId, deleted.batchId);
      expect(batch.nodeCount, 1);
      expect(batch.itemCount, 0);
      expect(batch.sampleNames, ['Empty']);
      expect(batch.deletedAt, t0);
    });

    test('無軟刪除資料時為空清單', () async {
      final db = createTestDatabase();
      await seedNamedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(t1));

      expect(await repo.watchDeletedBatches().first, isEmpty);
    });

    test('還原後批次消失；新的軟刪除後出現（live query）', () async {
      final db = createTestDatabase();
      await seedNamedTree(db);
      final repo = DriftTrashRepository(db, clock: FixedClock(t1));
      final watcher = StreamWatcher<List<DeletedBatchInfo>>(
        repo.watchDeletedBatches(),
      );
      addTearDown(watcher.dispose);

      // 第一筆：初始狀態（空）。
      expect(await watcher.next(), isEmpty);

      // 新的軟刪除 → 出現一個批次。
      final Future<List<DeletedBatchInfo>> deleteEvent = watcher.next();
      final deleted = await repo.softDeleteItem('zucchini');
      final List<DeletedBatchInfo> afterDelete = await deleteEvent;
      expect(afterDelete, hasLength(1));
      expect(afterDelete.single.batchId, deleted.batchId);
      expect(afterDelete.single.itemCount, 1);

      // 還原 → 批次消失。
      final Future<List<DeletedBatchInfo>> restoreEvent = watcher.next();
      await repo.restoreBatch(deleted.batchId);
      expect(await restoreEvent, isEmpty);

      // 再次軟刪除（子樹）→ 新批次出現。
      final Future<List<DeletedBatchInfo>> againEvent = watcher.next();
      final again = await repo.softDeleteSubtree('shelf');
      final List<DeletedBatchInfo> afterAgain = await againEvent;
      expect(afterAgain, hasLength(1));
      expect(afterAgain.single.batchId, again.batchId);
      expect(afterAgain.single.itemCount, 4);
      expect(afterAgain.single.nodeCount, 1);
      expect(afterAgain.single.sampleNames, [
        'Shelf',
        'Cherry',
        'Durian',
        'Eggplant',
        'Fig',
      ]);
    });
  });
}
