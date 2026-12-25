import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/tags/data/tag_repository_providers.dart';

/// 全部作用中標籤（live query；依 `name, id` 排序）。標籤管理頁的清單與
/// 設定頁的「N 個標籤」摘要共用。
final activeTagsProvider = StreamProvider.autoDispose<List<Tag>>((Ref ref) {
  return ref.watch(tagRepositoryProvider).watchActiveTags();
});

/// 標籤管理動作（改名、刪除）的單一入口。
///
/// 與 `tagActionsProvider`（物品詳情頁的附加／移除流程）分開，兩者的
/// Loading→Data/Error 轉移互不干擾。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// 每個動作執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；
/// 例外轉為 `AsyncError`（不吞錯，UI 以 `ref.listen` 呈現 SnackBar），
/// 同時以回傳值告知命令式呼叫端成敗。例外另經 [FlutterError.reportError]
/// 上報（library: `tag_management`），確保沒有監聽者時錯誤仍可見。
///
/// 並發規則：動作不可並發——改名對話框與刪除確認皆為 modal 流程，以此
/// 保證 state 的 Loading→Data/Error 轉移不交錯。
final tagManagementActionsProvider =
    AsyncNotifierProvider<TagManagementActions, void>(TagManagementActions.new);

final class TagManagementActions extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// 改名標籤（同交易刷新所有帶此標籤物品的 FTS）。成功回傳 true；
  /// 名稱空白或與另一個作用中標籤同名 → ArgumentError，回傳 false。
  Future<bool> rename(String tagId, String name) {
    return _run(() => ref.read(tagRepositoryProvider).renameTag(tagId, name));
  }

  /// 軟刪除標籤：**不會刪除物品**——`item_tags` 列保留，但 FTS 的
  /// `tag_names` 立即排除此標籤（同交易刷新）。成功回傳 true。
  Future<bool> delete(String tagId) {
    return _run(() => ref.read(tagRepositoryProvider).deleteTag(tagId));
  }

  /// 統一執行殼：AsyncLoading → 動作 → AsyncData / AsyncError。
  Future<bool> _run(Future<void> Function() action) async {
    state = const AsyncLoading<void>();
    try {
      await action();
      state = const AsyncData<void>(null);
      return true;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'tag_management',
          context: ErrorDescription('標籤管理動作失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return false;
    }
  }
}
