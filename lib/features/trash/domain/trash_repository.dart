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

  /// Restores every row marked with [batchId] (nodes, items, lots, media and
  /// the matching identifiers) and rebuilds the FTS rows of the restored
  /// items.
  Future<RestoreResult> restoreBatch(String batchId);
}
