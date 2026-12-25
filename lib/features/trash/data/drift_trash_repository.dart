import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

import '../domain/trash_repository.dart';

/// Drift-backed [TrashRepository].
///
/// Both operations run in a single transaction and mark/restore exactly one
/// batch: every row of a batch shares the same `deleted_at` timestamp and
/// `delete_batch_id`. `identifiers` has no `delete_batch_id` column, so its
/// rows are matched back by `deleted_at` equals the batch timestamp AND the
/// target belongs to the restored set (see the notes on the trade-off).
class DriftTrashRepository implements TrashRepository {
  DriftTrashRepository(this._db, {Clock? clock})
    : _clock = clock ?? const SystemClock();

  final AppDatabase _db;
  final Clock _clock;
  static const Uuid _uuid = Uuid();

  @override
  Future<SoftDeleteResult> softDeleteSubtree(String nodeId) {
    return _db.transaction(() async {
      final node = await _getNodeRow(nodeId);
      if (node == null || node.deletedAt != null) {
        throw EntityNotFoundException('Node', nodeId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      final batchId = _uuid.v4();
      final prefix = node.materialPath;

      // Active nodes of the subtree, target node included.
      final nodeRows = await _db
          .customSelect(
            'SELECT id FROM nodes '
            'WHERE substr(material_path, 1, length(?)) = ? '
            'AND deleted_at IS NULL',
            variables: [
              Variable.withString(prefix),
              Variable.withString(prefix),
            ],
            readsFrom: {_db.nodes},
          )
          .get();
      final nodeIds = nodeRows.map((row) => row.read<String>('id')).toList();

      // Active items below those nodes, collected before anything is marked.
      // The batch must only cover them; previously deleted items keep their
      // original batch untouched.
      final itemRows = await _db
          .customSelect(
            'SELECT id FROM items '
            'WHERE node_id IN ('
            '  SELECT id FROM nodes '
            '  WHERE substr(material_path, 1, length(?)) = ? '
            '  AND deleted_at IS NULL'
            ') AND deleted_at IS NULL',
            variables: [
              Variable.withString(prefix),
              Variable.withString(prefix),
            ],
            readsFrom: {_db.items, _db.nodes},
          )
          .get();
      final itemIds = itemRows.map((row) => row.read<String>('id')).toList();

      // Nodes: prefix update, then the batch id on the marked rows doubles as
      // the driver for every subquery below.
      await _db.customUpdate(
        'UPDATE nodes SET deleted_at = ?, delete_batch_id = ?, updated_at = ? '
        'WHERE substr(material_path, 1, length(?)) = ? '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(prefix),
          Variable.withString(prefix),
        ],
        updates: {_db.nodes},
      );

      // Items below the just-marked nodes; trg_items_after_soft_delete
      // removes their items_fts rows, so the items_fts table is declared as
      // an update source alongside items (trigger side effect).
      await _db.customUpdate(
        'UPDATE items SET deleted_at = ?, delete_batch_id = ?, updated_at = ? '
        'WHERE node_id IN (SELECT id FROM nodes WHERE delete_batch_id = ?) '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(batchId),
        ],
        updates: {_db.items, _db.itemsFts},
      );
      await _db.customUpdate(
        'UPDATE item_lots SET deleted_at = ?, delete_batch_id = ?, '
        'updated_at = ? '
        'WHERE item_id IN (SELECT id FROM items WHERE delete_batch_id = ?) '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(batchId),
        ],
        updates: {_db.itemLots},
      );
      await _db.customUpdate(
        'UPDATE media SET deleted_at = ?, delete_batch_id = ?, updated_at = ? '
        'WHERE item_id IN (SELECT id FROM items WHERE delete_batch_id = ?) '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(batchId),
        ],
        updates: {_db.media},
      );

      // identifiers carries no delete_batch_id; only deleted_at (and
      // updated_at) is stamped.
      await _db.customUpdate(
        "UPDATE identifiers SET deleted_at = ?, updated_at = ? "
        "WHERE target_type = 'NODE' "
        'AND target_id IN (SELECT id FROM nodes WHERE delete_batch_id = ?) '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withInt(now),
          Variable.withString(batchId),
        ],
        updates: {_db.identifiers},
      );
      await _db.customUpdate(
        "UPDATE identifiers SET deleted_at = ?, updated_at = ? "
        "WHERE target_type = 'ITEM' "
        'AND target_id IN (SELECT id FROM items WHERE delete_batch_id = ?) '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withInt(now),
          Variable.withString(batchId),
        ],
        updates: {_db.identifiers},
      );

      // One audit log per affected item.
      await _writeItemLogs(
        itemIds,
        actionType: 'SOFT_DELETE',
        note: 'batch:$batchId',
        createdAt: now,
      );

      return SoftDeleteResult(
        batchId: batchId,
        deletedAt: now,
        nodeCount: nodeIds.length,
        itemCount: itemIds.length,
      );
    });
  }

  @override
  Future<SoftDeleteResult> softDeleteItem(String itemId) {
    return _db.transaction(() async {
      final item = await _getItemRow(itemId);
      if (item == null || item.deletedAt != null) {
        throw EntityNotFoundException('Item', itemId);
      }
      final now = _clock.now().millisecondsSinceEpoch;
      final batchId = _uuid.v4();

      // The item itself; trg_items_after_soft_delete removes its items_fts
      // row, so items_fts is declared as an update source alongside items.
      await _db.customUpdate(
        'UPDATE items SET deleted_at = ?, delete_batch_id = ?, updated_at = ? '
        'WHERE id = ? AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(itemId),
        ],
        updates: {_db.items, _db.itemsFts},
      );

      // Active lots and media of the item join the batch; previously deleted
      // rows keep their original batch untouched.
      await _db.customUpdate(
        'UPDATE item_lots SET deleted_at = ?, delete_batch_id = ?, '
        'updated_at = ? '
        'WHERE item_id = ? AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(itemId),
        ],
        updates: {_db.itemLots},
      );
      await _db.customUpdate(
        'UPDATE media SET deleted_at = ?, delete_batch_id = ?, updated_at = ? '
        'WHERE item_id = ? AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withString(batchId),
          Variable.withInt(now),
          Variable.withString(itemId),
        ],
        updates: {_db.media},
      );

      // identifiers carries no delete_batch_id; only deleted_at (and
      // updated_at) is stamped.
      await _db.customUpdate(
        "UPDATE identifiers SET deleted_at = ?, updated_at = ? "
        "WHERE target_type = 'ITEM' "
        'AND target_id = ? '
        'AND deleted_at IS NULL',
        variables: [
          Variable.withInt(now),
          Variable.withInt(now),
          Variable.withString(itemId),
        ],
        updates: {_db.identifiers},
      );

      await _writeItemLogs(
        [itemId],
        actionType: 'SOFT_DELETE',
        note: 'batch:$batchId',
        createdAt: now,
      );

      return SoftDeleteResult(
        batchId: batchId,
        deletedAt: now,
        nodeCount: 0,
        itemCount: 1,
      );
    });
  }

  @override
  Future<RestoreResult> restoreBatch(String batchId) {
    return _db.transaction(() async {
      final nodeRows = await (_db.select(
        _db.nodes,
      )..where((tbl) => tbl.deleteBatchId.equals(batchId))).get();
      final itemRows = await (_db.select(
        _db.items,
      )..where((tbl) => tbl.deleteBatchId.equals(batchId))).get();
      if (nodeRows.isEmpty && itemRows.isEmpty) {
        throw EntityNotFoundException('DeleteBatch', batchId);
      }
      final nodeIds = nodeRows.map((row) => row.id).toList();
      final itemIds = itemRows.map((row) => row.id).toList();
      // Every row of the batch was stamped with the same timestamp; the batch
      // timestamp is what identifiers are matched back on.
      final batchDeletedAt = nodeRows.isNotEmpty
          ? nodeRows.first.deletedAt!
          : itemRows.first.deletedAt!;
      final now = _clock.now().millisecondsSinceEpoch;

      // Identifiers are restored first, while the batch ids on nodes/items
      // are still set and can drive the subqueries.
      await _db.customUpdate(
        'UPDATE identifiers SET deleted_at = NULL, updated_at = ? '
        'WHERE deleted_at = ? AND ('
        "  target_type = 'NODE' "
        '  AND target_id IN (SELECT id FROM nodes WHERE delete_batch_id = ?)'
        '  OR target_type = \'ITEM\' '
        '  AND target_id IN (SELECT id FROM items WHERE delete_batch_id = ?)'
        ')',
        variables: [
          Variable.withInt(now),
          Variable.withInt(batchDeletedAt),
          Variable.withString(batchId),
          Variable.withString(batchId),
        ],
        updates: {_db.identifiers},
      );

      await _db.customUpdate(
        'UPDATE nodes SET deleted_at = NULL, delete_batch_id = NULL, '
        'updated_at = ? WHERE delete_batch_id = ?',
        variables: [Variable.withInt(now), Variable.withString(batchId)],
        updates: {_db.nodes},
      );
      await _db.customUpdate(
        'UPDATE items SET deleted_at = NULL, delete_batch_id = NULL, '
        'updated_at = ? WHERE delete_batch_id = ?',
        variables: [Variable.withInt(now), Variable.withString(batchId)],
        updates: {_db.items},
      );
      await _db.customUpdate(
        'UPDATE item_lots SET deleted_at = NULL, delete_batch_id = NULL, '
        'updated_at = ? WHERE delete_batch_id = ?',
        variables: [Variable.withInt(now), Variable.withString(batchId)],
        updates: {_db.itemLots},
      );
      await _db.customUpdate(
        'UPDATE media SET deleted_at = NULL, delete_batch_id = NULL, '
        'updated_at = ? WHERE delete_batch_id = ?',
        variables: [Variable.withInt(now), Variable.withString(batchId)],
        updates: {_db.media},
      );

      // Location breadcrumbs of restored items must be recomputed now that
      // their ancestor nodes are active again.
      await syncItemsFts(_db, itemIds);

      await _writeItemLogs(
        itemIds,
        actionType: 'RESTORE',
        note: 'batch:$batchId',
        createdAt: now,
      );

      return RestoreResult(
        nodeCount: nodeIds.length,
        itemCount: itemIds.length,
      );
    });
  }

  /// 作用中批次的即時查詢（契約見 [TrashRepository.watchDeletedBatches]）。
  ///
  /// 單一 `UNION ALL` 查詢取出所有帶 `delete_batch_id` 的節點列與物品列
  /// （`is_node` 區分來源），以 `deleted_at DESC, is_node DESC, name` 排序
  /// 後在 Dart 端分組：同一 batchId 的列計數即為 nodeCount／itemCount，
  /// 排序保證「節點名在前、物品名在後、各依名稱」。`readsFrom` 同時涵蓋
  /// nodes 與 items，還原或新增軟刪除時 drift 自動重查並發出新值。
  @override
  Stream<List<DeletedBatchInfo>> watchDeletedBatches() {
    return _db
        .customSelect(
          'SELECT delete_batch_id AS batch_id, deleted_at AS deleted_at, '
          '1 AS is_node, name AS name '
          'FROM nodes '
          'WHERE delete_batch_id IS NOT NULL AND deleted_at IS NOT NULL '
          'UNION ALL '
          'SELECT delete_batch_id, deleted_at, 0, name '
          'FROM items '
          'WHERE delete_batch_id IS NOT NULL AND deleted_at IS NOT NULL '
          'ORDER BY deleted_at DESC, is_node DESC, name ASC',
          readsFrom: {_db.nodes, _db.items},
        )
        .watch()
        .map(_groupDeletedBatches);
  }

  /// 把「每列一個節點／物品」的查詢結果依 batchId 分組為批次清單
  /// （刪除時間新 → 舊，同一時間依 batchId）。同批各列的 `deleted_at`
  /// 相同；若資料不一致則取最早者，確保結果穩定。
  static List<DeletedBatchInfo> _groupDeletedBatches(List<QueryRow> rows) {
    final Map<String, _DeletedBatchRows> byBatchId =
        <String, _DeletedBatchRows>{};
    for (final QueryRow row in rows) {
      final String batchId = row.read<String>('batch_id');
      final _DeletedBatchRows batch = byBatchId.putIfAbsent(
        batchId,
        () => _DeletedBatchRows(batchId),
      );
      final int deletedAt = row.read<int>('deleted_at');
      if (batch.deletedAt == null || deletedAt < batch.deletedAt!) {
        batch.deletedAt = deletedAt;
      }
      if (row.read<int>('is_node') == 1) {
        batch.nodeNames.add(row.read<String>('name'));
      } else {
        batch.itemNames.add(row.read<String>('name'));
      }
    }
    final List<DeletedBatchInfo> batches =
        <DeletedBatchInfo>[
          for (final _DeletedBatchRows batch in byBatchId.values)
            DeletedBatchInfo(
              batchId: batch.batchId,
              deletedAt: DateTime.fromMillisecondsSinceEpoch(
                batch.deletedAt!,
                isUtc: true,
              ),
              nodeCount: batch.nodeNames.length,
              itemCount: batch.itemNames.length,
              sampleNames: <String>[
                ...batch.nodeNames,
                ...batch.itemNames,
              ].take(DeletedBatchInfo.maxSampleNames).toList(growable: false),
            ),
        ]..sort((DeletedBatchInfo a, DeletedBatchInfo b) {
          final int byTime = b.deletedAt.compareTo(a.deletedAt);
          return byTime != 0 ? byTime : a.batchId.compareTo(b.batchId);
        });
    return batches;
  }

  /// 刪除節點列（葉到根）、FTS 列與各關聯表列，回傳刪除筆數。
  ///
  /// 規格（DATABASE_DESIGN.md §4.3 + 任務政策）：
  /// * 只清除「自己」`deleted_at < cutoff` 的列；作用中或未滿 30 天的列
  ///   絕不清除，且不得靜默略過——若它們阻擋父節點刪除，改拋
  ///   [StateError] 讓整個交易回滾。
  /// * 節點以「反覆刪除無子節點者」由葉到根推進；一輪刪不到任何列卻仍有
  ///   剩餘時拋出 [StateError]。
  /// * `inventory_logs` 為稽核軌跡，規格未列為清除對象，一律保留。
  @override
  Future<PurgeResult> purgeExpired() {
    return _db.transaction(() async {
      final cutoff = _clock
          .now()
          .subtract(const Duration(days: kSoftDeleteRetentionDays))
          .millisecondsSinceEpoch;

      // -- (a) 節點集合與衝突檢查 -----------------------------------------
      // 過期節點（candidates）的子樹內若存在「作用中」或「刪除未滿 30 天」
      // 的子孫，父節點會受 FK RESTRICT 保護而無法刪除 → 明確拋錯回滾。
      final nodeBlockers = await _db
          .customSelect(
            'SELECT c.id AS node_id, c.name AS node_name, '
            '       d.id AS blocker_id '
            'FROM nodes c '
            'JOIN nodes d '
            '  ON substr(d.material_path, 1, length(c.material_path)) '
            '     = c.material_path '
            ' AND d.id != c.id '
            ' AND (d.deleted_at IS NULL OR d.deleted_at >= ?) '
            'WHERE c.deleted_at IS NOT NULL AND c.deleted_at < ? '
            'LIMIT 1',
            variables: [Variable.withInt(cutoff), Variable.withInt(cutoff)],
            readsFrom: {_db.nodes},
          )
          .get();
      if (nodeBlockers.isNotEmpty) {
        final row = nodeBlockers.first;
        throw StateError(
          'purgeExpired: 過期節點 ${row.read<String>('node_id')}'
          '（${row.read<String>('node_name')}）的子孫 '
          '${row.read<String>('blocker_id')} 仍為作用中或刪除未滿 '
          '$kSoftDeleteRetentionDays 天；依保留政策不得一併清除，'
          '本次清理已回滾。',
        );
      }

      // 過期節點之下若還有作用中（或未過期）的物品，刪除節點同樣會被
      // items.node_id 的 FK RESTRICT 擋下 → 一併改拋明確錯誤。
      final itemBlockers = await _db
          .customSelect(
            'SELECT i.id AS item_id '
            'FROM items i '
            'JOIN nodes n ON n.id = i.node_id '
            'WHERE n.deleted_at IS NOT NULL AND n.deleted_at < ? '
            'AND (i.deleted_at IS NULL OR i.deleted_at >= ?) '
            'LIMIT 1',
            variables: [Variable.withInt(cutoff), Variable.withInt(cutoff)],
            readsFrom: {_db.items, _db.nodes},
          )
          .get();
      if (itemBlockers.isNotEmpty) {
        throw StateError(
          'purgeExpired: 過期節點下存在作用中或刪除未滿 '
          '$kSoftDeleteRetentionDays 天的物品 '
          '(${itemBlockers.first.read<String>('item_id')})；'
          '依保留政策不得一併清除，本次清理已回滾。',
        );
      }

      // 經上述檢查後，候選過期節點子樹內的所有節點都必過期，因此
      // nodeSet 與「deleted_at < cutoff 的節點」等價，itemSet 為
      // 「deleted_at < cutoff 的 items」；以下各集合皆以相同條件推導。

      // -- (c) 先收集檔案路徑（此時不刪檔案；實體檔於交易 commit 後由
      //        MediaFileCleanupService 清理）---------------------------------
      final mediaPathRows = await _db
          .customSelect(
            'SELECT file_path, thumb_path, original_path FROM media '
            'WHERE item_id IN ('
            '  SELECT id FROM items '
            '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
            ') '
            'OR (deleted_at IS NOT NULL AND deleted_at < ?)',
            variables: [Variable.withInt(cutoff), Variable.withInt(cutoff)],
            readsFrom: {_db.media, _db.items},
          )
          .get();
      final pathSet = <String>{};
      for (final row in mediaPathRows) {
        for (final path in [
          row.read<String>('file_path'),
          row.readNullable<String>('thumb_path'),
          row.readNullable<String>('original_path'),
        ]) {
          if (path != null && path.isNotEmpty) {
            pathSet.add(path);
          }
        }
      }
      final nodePathRows = await _db
          .customSelect(
            'SELECT background_image_path FROM nodes '
            'WHERE deleted_at IS NOT NULL AND deleted_at < ? '
            'AND background_image_path IS NOT NULL',
            variables: [Variable.withInt(cutoff)],
            readsFrom: {_db.nodes},
          )
          .get();
      for (final row in nodePathRows) {
        final path = row.read<String>('background_image_path');
        if (path.isNotEmpty) {
          pathSet.add(path);
        }
      }
      final relativePaths = pathSet.toList()..sort();

      // -- (d) 依序硬刪除：items_fts → media → item_tags → identifiers
      //        → item_lots → items → nodes（葉到根）------------------------
      final removedFtsRows = await _db.customUpdate(
        'DELETE FROM items_fts WHERE item_id IN ('
        '  SELECT id FROM items '
        '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
        ')',
        variables: [Variable.withInt(cutoff)],
        updates: {_db.itemsFts},
      );
      final purgedMedia = await _db.customUpdate(
        'DELETE FROM media '
        'WHERE item_id IN ('
        '  SELECT id FROM items '
        '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
        ') '
        'OR (deleted_at IS NOT NULL AND deleted_at < ?)',
        variables: [Variable.withInt(cutoff), Variable.withInt(cutoff)],
        updates: {_db.media},
      );
      final purgedItemTags = await _db.customUpdate(
        'DELETE FROM item_tags WHERE item_id IN ('
        '  SELECT id FROM items '
        '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
        ')',
        variables: [Variable.withInt(cutoff)],
        updates: {_db.itemTags},
      );
      final purgedIdentifiers = await _db.customUpdate(
        'DELETE FROM identifiers '
        'WHERE (deleted_at IS NOT NULL AND deleted_at < ?) '
        "OR (target_type = 'NODE' AND target_id IN ("
        '  SELECT id FROM nodes '
        '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
        ')) '
        "OR (target_type = 'ITEM' AND target_id IN ("
        '  SELECT id FROM items '
        '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
        '))',
        variables: [
          Variable.withInt(cutoff),
          Variable.withInt(cutoff),
          Variable.withInt(cutoff),
        ],
        updates: {_db.identifiers},
      );
      final purgedLots = await _db.customUpdate(
        'DELETE FROM item_lots WHERE item_id IN ('
        '  SELECT id FROM items '
        '  WHERE deleted_at IS NOT NULL AND deleted_at < ?'
        ')',
        variables: [Variable.withInt(cutoff)],
        updates: {_db.itemLots},
      );
      final purgedItems = await _db.customUpdate(
        'DELETE FROM items '
        'WHERE deleted_at IS NOT NULL AND deleted_at < ?',
        variables: [Variable.withInt(cutoff)],
        updates: {_db.items},
      );

      // 節點由葉到根：反覆刪除「過期且已無任何子節點」者。
      var purgedNodes = 0;
      while (true) {
        final deleted = await _db.customUpdate(
          'DELETE FROM nodes '
          'WHERE deleted_at IS NOT NULL AND deleted_at < ? '
          'AND NOT EXISTS ('
          '  SELECT 1 FROM nodes child WHERE child.parent_id = nodes.id'
          ')',
          variables: [Variable.withInt(cutoff)],
          updates: {_db.nodes},
        );
        if (deleted == 0) {
          break;
        }
        purgedNodes += deleted;
      }
      final remaining = await _db
          .customSelect(
            'SELECT COUNT(*) AS count FROM nodes '
            'WHERE deleted_at IS NOT NULL AND deleted_at < ?',
            variables: [Variable.withInt(cutoff)],
            readsFrom: {_db.nodes},
          )
          .getSingle();
      final remainingCount = remaining.read<int>('count');
      if (remainingCount > 0) {
        throw StateError(
          'purgeExpired: 一輪迴圈未能刪除任何節點但仍有 $remainingCount '
          '個過期節點殘留（父子關係不一致）；本次清理已回滾。',
        );
      }

      return PurgeResult(
        cutoff: cutoff,
        purgedNodes: purgedNodes,
        purgedItems: purgedItems,
        purgedLots: purgedLots,
        purgedMedia: purgedMedia,
        purgedItemTags: purgedItemTags,
        purgedIdentifiers: purgedIdentifiers,
        removedFtsRows: removedFtsRows,
        relativePaths: relativePaths,
      );
    });
  }

  Future<Node?> _getNodeRow(String id) {
    return (_db.select(
      _db.nodes,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<Item?> _getItemRow(String id) {
    return (_db.select(
      _db.items,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<void> _writeItemLogs(
    List<String> itemIds, {
    required String actionType,
    required String note,
    required int createdAt,
  }) async {
    for (final itemId in itemIds) {
      await _db
          .into(_db.inventoryLogs)
          .insert(
            InventoryLogsCompanion.insert(
              id: _uuid.v4(),
              itemId: itemId,
              actionType: actionType,
              createdAt: createdAt,
              note: Value(note),
            ),
          );
    }
  }
}

/// 分組期間累積單一批次的列（`deletedAt` 為該批最早的 `deleted_at`；
/// 名稱清單沿用查詢的排序）。
final class _DeletedBatchRows {
  _DeletedBatchRows(this.batchId);

  final String batchId;
  int? deletedAt;
  final List<String> nodeNames = <String>[];
  final List<String> itemNames = <String>[];
}
