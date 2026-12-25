import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/tags/data/tag_repository_providers.dart';

/// 標籤動作（建立並取得、附加、移除、改名、刪除）的單一入口。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// **並發規則：動作不可並發**——標籤管理 sheet 為 modal 序列流程（勾選
/// 切換於前一次動作完成前不重複觸發），以此保證 state 的
/// Loading→Data/Error 轉移不交錯。
///
/// 每個動作執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；
/// 例外轉為 `AsyncError`（不吞錯，UI 以 `ref.listen` 呈現 SnackBar）。
/// 例外另經 [FlutterError.reportError] 上報（library: `tag_actions`），
/// 確保沒有監聽者時錯誤仍可見。
final tagActionsProvider = AsyncNotifierProvider<TagActionsNotifier, void>(
  TagActionsNotifier.new,
);

final class TagActionsNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// 以名稱取得（或建立）標籤。成功回傳標籤；名稱空白等失敗回傳
  /// null（state 已轉為 AsyncError）。
  Future<Tag?> findOrCreate(String name) {
    return _run<Tag?>(
      () => ref.read(tagRepositoryProvider).findOrCreateTag(name),
    );
  }

  /// 附加標籤至物品（同交易刷新 FTS）。成功回傳 true。
  Future<bool> attach(String itemId, String tagId) {
    return _runFlag(
      () => ref.read(tagRepositoryProvider).attachTag(itemId, tagId),
    );
  }

  /// 從物品移除標籤（同交易刷新 FTS；重複移除拋
  /// [EntityNotFoundException]）。成功回傳 true。
  Future<bool> detach(String itemId, String tagId) {
    return _runFlag(
      () => ref.read(tagRepositoryProvider).detachTag(itemId, tagId),
    );
  }

  /// 改名標籤（同步所有帶此標籤物品的 FTS）。成功回傳 true。
  Future<bool> rename(String tagId, String name) {
    return _runFlag(
      () => ref.read(tagRepositoryProvider).renameTag(tagId, name),
    );
  }

  /// 軟刪除標籤（`item_tags` 列保留；FTS 立即排除）。成功回傳 true。
  Future<bool> delete(String tagId) {
    return _runFlag(() => ref.read(tagRepositoryProvider).deleteTag(tagId));
  }

  /// 統一執行殼：AsyncLoading → 動作 → AsyncData / AsyncError。
  ///
  /// 例外除了寫入 state，另經 [FlutterError.reportError] 上報（非
  /// `print`）：即使沒有任何 `ref.listen` 監聽者，錯誤也不會靜默消失。
  Future<T?> _run<T>(Future<T> Function() action) async {
    state = const AsyncLoading<void>();
    try {
      final T result = await action();
      state = const AsyncData<void>(null);
      return result;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'tag_actions',
          context: ErrorDescription('標籤動作失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return null;
    }
  }

  /// 布林回傳版：成功 true、失敗 false（細節保留在 AsyncError state）。
  Future<bool> _runFlag(Future<void> Function() action) async {
    final bool? ok = await _run<bool>(() async {
      await action();
      return true;
    });
    return ok ?? false;
  }
}
