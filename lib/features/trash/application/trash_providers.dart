import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

/// 最近刪除的作用中批次清單（live query；還原或新增軟刪除後自動發出
/// 新值，見 `TrashRepository.watchDeletedBatches`）。最近刪除頁的批次
/// 卡片與設定頁的「N 個批次」摘要共用。
final deletedBatchesProvider =
    StreamProvider.autoDispose<List<DeletedBatchInfo>>((Ref ref) {
      return ref.watch(trashRepositoryProvider).watchDeletedBatches();
    });

/// 最近刪除動作（整批還原）的單一入口。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// 執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)` 並回傳
/// [RestoreResult]；例外轉為 `AsyncError` 並回傳 null（不吞錯，UI 以
/// `ref.listen` 呈現 SnackBar）。例外另經 [FlutterError.reportError] 上報
/// （library: `trash_actions`），確保沒有監聽者時錯誤仍可見。
///
/// 並發規則：動作不可並發——還原確認對話框為 modal 流程，且執行期間
/// 頁面停用還原鈕，以此保證 state 的 Loading→Data/Error 轉移不交錯。
final trashActionsProvider = AsyncNotifierProvider<TrashActionsNotifier, void>(
  TrashActionsNotifier.new,
);

final class TrashActionsNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// 整批還原 [batchId]（節點、物品、批次、媒體與對應的 identifiers，
  /// 並重建 FTS）。成功回還原結果；失敗回傳 null（state 已轉為
  /// AsyncError）。
  Future<RestoreResult?> restoreBatch(String batchId) async {
    state = const AsyncLoading<void>();
    try {
      final RestoreResult result = await ref
          .read(trashRepositoryProvider)
          .restoreBatch(batchId);
      state = const AsyncData<void>(null);
      return result;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'trash_actions',
          context: ErrorDescription('還原批次失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return null;
    }
  }
}

/// 把 `trashActionsProvider` 拋出的例外轉為使用者可讀的 SnackBar 訊息
/// （不靜默：未知例外顯示通用失敗訊息，細節保留在 AsyncError state）。
///
/// * [EntityNotFoundException]：批次已不存在（可能已還原或已被清理）。
/// * 其餘：通用訊息。
String trashActionErrorMessage(Object error) {
  if (error is EntityNotFoundException) {
    return '此批次已不存在，可能已被還原或清除';
  }
  return '還原失敗，請再試一次';
}
