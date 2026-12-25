import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';
import 'package:my_home_inventory/features/tags/data/tag_repository_providers.dart';

/// [nodeId] 內作用中物品的彙整（總量、最早到期），SQL 端聚合、
/// 資料變動後自動發出新值（見 `ItemRepository.watchItemSummariesInNode`）。
final itemSummariesProvider = StreamProvider.autoDispose
    .family<List<ItemSummary>, String>((Ref ref, String nodeId) {
      return ref.watch(itemRepositoryProvider).watchItemSummariesInNode(nodeId);
    });

/// [itemId] 的作用中批次清單（FEFO 排序：到期日升冪、無到期日最後）。
final itemLotsProvider = StreamProvider.autoDispose
    .family<List<ItemLot>, String>((Ref ref, String itemId) {
      return ref.watch(itemRepositoryProvider).watchActiveLots(itemId);
    });

/// 單一物品的 live 查詢；物品不存在或軟刪除後發出 null。
final itemProvider = StreamProvider.autoDispose.family<Item?, String>((
  Ref ref,
  String itemId,
) {
  return ref.watch(itemRepositoryProvider).watchItem(itemId);
});

/// [itemId] 的異動紀錄（最新在前，上限 100 筆；資料變動後自動發出
/// 新值）。物品詳情頁的「異動紀錄」區使用。
final itemLogsProvider = StreamProvider.autoDispose
    .family<List<InventoryLog>, String>((Ref ref, String itemId) {
      return ref.watch(itemRepositoryProvider).watchLogs(itemId);
    });

/// [itemId] 所在位置的麵包屑（根 → 節點）。以
/// `ref.watch(itemProvider(itemId)).value?.nodeId` 為輸入：物品搬移後
/// `itemProvider` 發出新的 `node_id`，麵包屑隨之重新計算；物品不存在
/// （尚未載入或已刪除）時為空字串。
final itemBreadcrumbProvider = FutureProvider.autoDispose
    .family<String, String>((Ref ref, String itemId) async {
      final AsyncValue<Item?> itemAsync = ref.watch(itemProvider(itemId));
      final String? nodeId = itemAsync.value?.nodeId;
      if (nodeId == null) {
        return '';
      }
      return ref.watch(nodeRepositoryProvider).getBreadcrumb(nodeId);
    });

/// [itemId] 的標籤清單（live query；附加／移除後自動發出新值）。
final itemTagsProvider = StreamProvider.autoDispose.family<List<Tag>, String>((
  Ref ref,
  String itemId,
) {
  return ref.watch(tagRepositoryProvider).watchTagsOfItem(itemId);
});

/// 全部作用中標籤（live query；`TagManagerSheet` 的勾選清單）。
final allTagsProvider = StreamProvider.autoDispose<List<Tag>>((Ref ref) {
  return ref.watch(tagRepositoryProvider).watchActiveTags();
});
