/// Summary of one purge run (DATABASE_DESIGN.md §4.3: 30 天過期軟刪除硬清理).
class PurgeResult {
  /// Cutoff timestamp (epoch ms UTC): rows soft-deleted before this instant
  /// were eligible. `now - kSoftDeleteRetentionDays` at execution time.
  final int cutoff;

  /// Hard-deleted nodes (leaf-to-root).
  final int purgedNodes;

  /// Hard-deleted items.
  final int purgedItems;

  /// Hard-deleted lots (all lots of the purged items).
  final int purgedLots;

  /// Hard-deleted media rows.
  final int purgedMedia;

  /// Hard-deleted item_tags rows (all tags of the purged items).
  final int purgedItemTags;

  /// Hard-deleted identifiers.
  final int purgedIdentifiers;

  /// `items_fts` rows removed during the purge (normally already gone via the
  /// soft-delete trigger; non-zero only for stale index rows).
  final int removedFtsRows;

  /// Media and node background image paths whose rows were purged,
  /// deduplicated and sorted. Files are deleted by
  /// MediaFileCleanupService **after** the transaction committed.
  final List<String> relativePaths;

  const PurgeResult({
    required this.cutoff,
    required this.purgedNodes,
    required this.purgedItems,
    required this.purgedLots,
    required this.purgedMedia,
    required this.purgedItemTags,
    required this.purgedIdentifiers,
    required this.removedFtsRows,
    required this.relativePaths,
  });
}

/// Summary of one subtree soft delete.
class SoftDeleteResult {
  /// Batch id shared by every row marked in this delete batch
  /// (`delete_batch_id`).
  final String batchId;

  /// Timestamp (epoch milliseconds UTC) written to every `deleted_at` of the
  /// batch.
  final int deletedAt;

  /// Number of nodes marked (the target node plus its active descendants).
  final int nodeCount;

  /// Number of active items marked.
  final int itemCount;

  const SoftDeleteResult({
    required this.batchId,
    required this.deletedAt,
    required this.nodeCount,
    required this.itemCount,
  });
}

/// Summary of one batch restore.
class RestoreResult {
  /// Number of nodes restored.
  final int nodeCount;

  /// Number of items restored.
  final int itemCount;

  const RestoreResult({required this.nodeCount, required this.itemCount});
}

/// 「最近刪除」中的一個作用中批次（同一 `delete_batch_id` 的 nodes／
/// items），供最近刪除頁顯示與整批還原。
class DeletedBatchInfo {
  /// 建立批次資訊。
  const DeletedBatchInfo({
    required this.batchId,
    required this.deletedAt,
    required this.nodeCount,
    required this.itemCount,
    required this.sampleNames,
  });

  /// [sampleNames] 的上限。
  static const int maxSampleNames = 5;

  /// 批次 id（`delete_batch_id`）。
  final String batchId;

  /// 批次的刪除時間（`deleted_at`；同批各列相同，UTC instant）。
  final DateTime deletedAt;

  /// 目前標記為此批次的節點數。
  final int nodeCount;

  /// 目前標記為此批次的物品數。
  final int itemCount;

  /// 代表性名稱，最多 [maxSampleNames] 個：先節點名、再物品名，兩組
  /// 各依名稱排序（SQLite BINARY collation，即 UTF-8 碼點序）。
  final List<String> sampleNames;

  @override
  bool operator ==(Object other) {
    return other is DeletedBatchInfo &&
        other.batchId == batchId &&
        other.deletedAt == deletedAt &&
        other.nodeCount == nodeCount &&
        other.itemCount == itemCount &&
        _sameNames(other.sampleNames);
  }

  bool _sameNames(List<String> other) {
    if (other.length != sampleNames.length) {
      return false;
    }
    for (var i = 0; i < sampleNames.length; i++) {
      if (other[i] != sampleNames[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(batchId, deletedAt, nodeCount, itemCount);

  @override
  String toString() =>
      'DeletedBatchInfo($batchId, ${deletedAt.toIso8601String()}, '
      'nodes: $nodeCount, items: $itemCount, $sampleNames)';
}

/// Repository contract for the “recently deleted” lifecycle
/// (DATABASE_DESIGN.md §4.2): whole-subtree soft delete and whole-batch
/// restore. Node/item deletion is intentionally not part of the spaces
/// feature.
abstract class TrashRepository {
  /// Soft-deletes the active subtree rooted at [nodeId]: its nodes, items,
  /// the items' lots and media, and the identifiers of those targets all get
  /// the same `deleted_at` and a fresh `delete_batch_id`. Previously deleted
  /// descendants keep their original batch.
  Future<SoftDeleteResult> softDeleteSubtree(String nodeId);

  /// Soft-deletes a single active item with [itemId]: the item, its active
  /// lots and media, and its ITEM-targeted identifiers all get the same
  /// `deleted_at` (and `delete_batch_id` where the column exists). The FTS
  /// row is removed by the soft-delete trigger in the same statement. A
  /// `SOFT_DELETE` audit log with note `batch:<uuid>` is written.
  Future<SoftDeleteResult> softDeleteItem(String itemId);

  /// Restores every row marked with [batchId] (nodes, items, lots, media and
  /// the matching identifiers) and rebuilds the FTS rows of the restored
  /// items.
  Future<RestoreResult> restoreBatch(String batchId);

  /// 作用中「最近刪除」批次的即時查詢：以 `delete_batch_id` 分組，批次
  /// 集合為 nodes 與 items 的聯集（僅含節點、沒有物品的批次也會列出），
  /// 依刪除時間新 → 舊（同一時間再依 batchId）。還原或新增軟刪除後自動
  /// 發出新值；訂閱的第一筆事件為當下的批次清單。
  Stream<List<DeletedBatchInfo>> watchDeletedBatches();

  /// Hard-deletes rows soft-deleted more than [kSoftDeleteRetentionDays] ago
  /// (DATABASE_DESIGN.md §4.3), inside one transaction:
  ///
  /// * only rows whose **own** `deleted_at` is before the cutoff are purged —
  ///   active rows and rows still inside the retention window are never
  ///   touched. Where such a row would block purging (an active or recent
  ///   descendant below an expired node), a [StateError] is thrown and the
  ///   transaction rolls back instead of silently skipping;
  /// * deletion order: `items_fts` → `media` → `item_tags` → `identifiers` →
  ///   `item_lots` → `items` → `nodes` (nodes leaf-to-root);
  /// * `inventory_logs` are audit records and are kept;
  /// * file paths of purged media / node backgrounds are collected and
  ///   returned; the actual files are removed by MediaFileCleanupService
  ///   after this transaction has committed.
  Future<PurgeResult> purgeExpired();
}
