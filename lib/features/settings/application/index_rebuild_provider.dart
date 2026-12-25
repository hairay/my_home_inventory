import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';

/// 「重建搜尋索引」動作的單一入口（PRD §3-8：FTS5 索引重建）。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// 執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；例外轉為
/// `AsyncError`（不吞錯，UI 以 `ref.listen` 呈現 SnackBar），同時以回傳值
/// 告知命令式呼叫端成敗。例外另經 [FlutterError.reportError] 上報
/// （library: `index_rebuild`），確保沒有監聽者時錯誤仍可見。
///
/// 並發規則：動作不可並發——確認對話框為 modal 流程，且執行期間按鈕
/// 停用，以此保證 state 的 Loading→Data/Error 轉移不交錯。
final indexRebuildProvider = AsyncNotifierProvider<IndexRebuildNotifier, void>(
  IndexRebuildNotifier.new,
);

final class IndexRebuildNotifier extends AsyncNotifier<void> {
  /// 初始為資料狀態（尚未執行過）；`build()` 同步回傳，避免初值短暫為
  /// Loading 而讓按鈕在首幀被停用。
  @override
  void build() {}

  /// 清空並完整重建 `items_fts`（單一交易）。成功回傳 true；失敗回傳
  /// false（state 已轉為 AsyncError）。
  Future<bool> rebuild() async {
    state = const AsyncLoading<void>();
    try {
      await ref.read(searchRepositoryProvider).rebuildItemsFts();
      state = const AsyncData<void>(null);
      return true;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'index_rebuild',
          context: ErrorDescription('重建搜尋索引失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return false;
    }
  }
}

/// 重建索引失敗時的 SnackBar 訊息（設定頁 `ref.listen` 使用）。
const String kIndexRebuildFailedMessage = '重建搜尋索引失敗，請再試一次';
