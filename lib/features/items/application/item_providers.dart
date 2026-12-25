import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';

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
