import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

final DateTime _deleteTime = DateTime.utc(2026, 1, 1, 12, 0);
final DateTime _restoreTime = DateTime.utc(2026, 1, 10, 9, 0);
final int _deleteMillis = _deleteTime.millisecondsSinceEpoch;
final int _restoreMillis = _restoreTime.millisecondsSinceEpoch;
const int _seedTime = 1000;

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
}
