import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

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
      // removes their items_fts rows.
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
        updates: {_db.items},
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

  Future<Node?> _getNodeRow(String id) {
    return (_db.select(
      _db.nodes,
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
