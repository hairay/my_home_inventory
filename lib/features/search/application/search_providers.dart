import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/spaces/application/move_target.dart';
import 'package:my_home_inventory/features/spaces/application/spaces_providers.dart';
import 'package:my_home_inventory/features/tags/data/tag_repository_providers.dart';

/// 搜尋查詢字串（trim 後儲存；即時搜尋由 UI 端 debounce 250ms 後寫入）。
final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

final class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  /// 設定查詢（trim 後儲存，純空白視為空查詢）。
  void setQuery(String raw) {
    state = raw.trim();
  }
}

/// 搜尋篩選條件（位置子樹／到期狀態／低庫存／標籤 any-of）。
///
/// 篩選面板的每次變更即時寫入（與結果頁同步）；`clear()` 重設全部條件。
final itemFilterProvider = NotifierProvider<ItemFilterNotifier, ItemFilter>(
  ItemFilterNotifier.new,
);

final class ItemFilterNotifier extends Notifier<ItemFilter> {
  @override
  ItemFilter build() => const ItemFilter();

  /// 設定到期狀態篩選。
  void setExpiry(ExpiryFilter expiry) {
    state = state.copyWith(expiry: expiry);
  }

  /// 切換「只顯示低庫存」。
  void toggleLowStock() {
    state = state.copyWith(lowStockOnly: !state.lowStockOnly);
  }

  /// 切換一個標籤的勾選狀態（any-of 集合）。
  void toggleTag(String tagId) {
    final Set<String> next = <String>{...state.tagIds};
    if (!next.remove(tagId)) {
      next.add(tagId);
    }
    state = state.copyWith(tagIds: next);
  }

  /// 設定位置篩選（節點 id，其子樹含本身；null = 全部）。
  void setLocation(String? nodeId) {
    state = state.copyWith(locationNodeId: nodeId);
  }

  /// 清除全部篩選條件。
  void clear() {
    state = const ItemFilter();
  }
}

/// 搜尋結果：watch 查詢、篩選條件與注入時鐘，任一變動即重新訂閱
/// repository 的即時串流（`watchWithFilter`）；物品、節點、批次、標籤
/// 或 FTS 索引資料變動時，drift 自動發出新結果（搜尋分頁常駐於
/// `StatefulShellRoute.indexedStack`，不會因切換分頁而遺失訂閱）。
///
/// 空查詢且無篩選時直接回傳空清單，**不觸發 repository**（不查 DB）。
/// 「今天」取自 `clockProvider`（注入時鐘；跨午夜回前景時由 App 層
/// invalidate 本 provider 重算）。
final searchResultsProvider = StreamProvider.autoDispose<List<SearchHit>>((
  Ref ref,
) {
  final String query = ref.watch(searchQueryProvider);
  final ItemFilter filter = ref.watch(itemFilterProvider);
  if (query.isEmpty && !filter.isActive) {
    return Stream<List<SearchHit>>.value(const <SearchHit>[]);
  }
  final DateTime now = ref.watch(clockProvider).now();
  return ref
      .watch(searchRepositoryProvider)
      .watchWithFilter(query, filter, now: now);
});

/// 篩選面板可勾選的標籤（作用中標籤，live query）。
final availableTagsProvider = StreamProvider.autoDispose<List<Tag>>((Ref ref) {
  return ref.watch(tagRepositoryProvider).watchActiveTags();
});

/// 位置篩選的候選節點：全部作用中節點（`listMoveTargets('')`）附根到
/// 節點的麵包屑；選擇任一節點即篩選「該節點的子樹（含本身）」。
///
/// 重用 `moveTargetsProvider('')` 的既有組合（不排除任何子樹）。
final filterLocationTargetsProvider =
    FutureProvider.autoDispose<List<MoveTarget>>((Ref ref) {
      return ref.watch(moveTargetsProvider('').future);
    });
