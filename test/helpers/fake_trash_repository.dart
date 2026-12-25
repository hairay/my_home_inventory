import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

/// 記錄 `purgeExpired` 呼叫次數的假 [TrashRepository]（供驗證「啟動清理
/// 執行一次」）；其餘能力未提供，呼叫即拋出，避免測試誤用。
///
/// [purgeError] 非 null 時 `purgeExpired` 一律拋出該例外（模擬清理失敗）。
final class CountingTrashRepository implements TrashRepository {
  int purgeCalls = 0;
  Object? purgeError;

  @override
  Future<PurgeResult> purgeExpired() async {
    purgeCalls++;
    final Object? error = purgeError;
    if (error != null) {
      throw error;
    }
    return const PurgeResult(
      cutoff: 0,
      purgedNodes: 0,
      purgedItems: 0,
      purgedLots: 0,
      purgedMedia: 0,
      purgedItemTags: 0,
      purgedIdentifiers: 0,
      removedFtsRows: 0,
      relativePaths: <String>[],
    );
  }

  Never _unsupported() => throw StateError('測試假實作未提供此能力');

  @override
  Never softDeleteSubtree(String nodeId) => _unsupported();

  @override
  Never softDeleteItem(String itemId) => _unsupported();

  @override
  Never restoreBatch(String batchId) => _unsupported();

  @override
  Never watchDeletedBatches() => _unsupported();
}

/// 轉發給 [inner] 的假 [TrashRepository]：未指定 override 的方法直接交給
/// [inner]，指定的 override 取代之行為（供 widget 測試製造單一能力失敗）。
final class DelegatingTrashRepository implements TrashRepository {
  DelegatingTrashRepository(
    this.inner, {
    this.restoreBatchOverride,
    this.watchDeletedBatchesOverride,
    this.purgeExpiredOverride,
  });

  final TrashRepository inner;
  final Future<RestoreResult> Function(String batchId)? restoreBatchOverride;
  final Stream<List<DeletedBatchInfo>> Function()? watchDeletedBatchesOverride;
  final Future<PurgeResult> Function()? purgeExpiredOverride;

  @override
  Future<SoftDeleteResult> softDeleteSubtree(String nodeId) =>
      inner.softDeleteSubtree(nodeId);

  @override
  Future<SoftDeleteResult> softDeleteItem(String itemId) =>
      inner.softDeleteItem(itemId);

  @override
  Future<RestoreResult> restoreBatch(String batchId) {
    return restoreBatchOverride?.call(batchId) ?? inner.restoreBatch(batchId);
  }

  @override
  Stream<List<DeletedBatchInfo>> watchDeletedBatches() {
    return watchDeletedBatchesOverride?.call() ?? inner.watchDeletedBatches();
  }

  @override
  Future<PurgeResult> purgeExpired() {
    return purgeExpiredOverride?.call() ?? inner.purgeExpired();
  }
}
