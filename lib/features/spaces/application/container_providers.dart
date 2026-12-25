import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';

/// 單一節點（空間或容器）的 live 查詢；節點不存在或軟刪除後發出 null。
final nodeProvider = StreamProvider.autoDispose.family<Node?, String>((
  Ref ref,
  String nodeId,
) {
  return ref.watch(nodeRepositoryProvider).watchNode(nodeId);
});

/// 麵包屑的一層（可點擊導航到 `/spaces/<id>`）。
final class BreadcrumbCrumb {
  /// 節點 id。
  final String id;

  /// 顯示名稱。
  final String name;

  const BreadcrumbCrumb({required this.id, required this.name});
}

/// [nodeId] 的根 → 目前的麵包屑（含自身），由
/// `NodeRepository.getAncestors`（`material_path` 各層）組成。節點不存在
/// 或祖先鏈斷裂時為空清單（getAncestors 以空清單表達缺失，不拋例外）。
final breadcrumbProvider = FutureProvider.autoDispose
    .family<List<BreadcrumbCrumb>, String>((Ref ref, String nodeId) async {
      final List<Node> chain = await ref
          .watch(nodeRepositoryProvider)
          .getAncestors(nodeId);
      return <BreadcrumbCrumb>[
        for (final Node node in chain)
          BreadcrumbCrumb(id: node.id, name: node.name),
      ];
    });

/// [nodeId] 直接子層中的作用中容器（不含空間——空間僅存在於根層）。
final childContainersProvider = StreamProvider.autoDispose
    .family<List<Node>, String>((Ref ref, String nodeId) {
      return ref
          .watch(nodeRepositoryProvider)
          .watchActiveChildren(nodeId)
          .map(
            (List<Node> children) => children
                .where(
                  (Node child) =>
                      child.nodeType == NodeType.container.storageValue,
                )
                .toList(growable: false),
          );
    });

/// [nodeId] 內物品彙整，套用全 App 排序偏好（`sortModeProvider`）後的
/// 結果。回傳 [AsyncValue] 讓 UI 直接沿用 summaries 的載入／錯誤狀態；
/// 排序偏好載入中或值損壞時回退預設排序（名稱）。
final sortedItemSummariesProvider = Provider.autoDispose
    .family<AsyncValue<List<ItemSummary>>, String>((Ref ref, String nodeId) {
      final AsyncValue<List<ItemSummary>> summaries = ref.watch(
        itemSummariesProvider(nodeId),
      );
      final AsyncValue<SortMode> sortMode = ref.watch(sortModeProvider);
      final SortMode mode = sortMode.value ?? kDefaultSortMode;
      return summaries.whenData(
        (List<ItemSummary> list) => sortItemSummaries(list, mode),
      );
    });

/// 依 [mode] 排序物品彙整（P2-0 `SortMode`：name／expiry／quantity／
/// updatedAt）。所有比較鍵相同時以物品 id 收尾，順序完全穩定（同名、
/// 同數量、同更新時間的物品不會因排序往返跳動）。
///
/// 規則（PRD §3.3）：
/// * name：品名升冪。
/// * expiry：最早到期日升冪；無到期日的物品排最後。
/// * quantity：總量由大到小。
/// * updatedAt：物品更新時間由新到舊。
List<ItemSummary> sortItemSummaries(
  List<ItemSummary> summaries,
  SortMode mode,
) {
  final List<ItemSummary> sorted = List<ItemSummary>.of(summaries);
  sorted.sort((ItemSummary a, ItemSummary b) {
    switch (mode) {
      case SortMode.name:
        final int byName = a.item.name.compareTo(b.item.name);
        if (byName != 0) {
          return byName;
        }
      case SortMode.expiry:
        final DateTime? aExpiry = a.earliestExpiry;
        final DateTime? bExpiry = b.earliestExpiry;
        if (aExpiry == null || bExpiry == null) {
          // 恰有一方無到期日：有到期日者在前（無到期日排最後）。
          if ((aExpiry == null) != (bExpiry == null)) {
            return aExpiry == null ? 1 : -1;
          }
        } else if (aExpiry != bExpiry) {
          return aExpiry.compareTo(bExpiry);
        }
      case SortMode.quantity:
        final int byQuantity = b.totalQuantity.compareTo(a.totalQuantity);
        if (byQuantity != 0) {
          return byQuantity;
        }
      case SortMode.updatedAt:
        final int byUpdated = b.item.updatedAt.compareTo(a.item.updatedAt);
        if (byUpdated != 0) {
          return byUpdated;
        }
    }
    return a.item.id.compareTo(b.item.id);
  });
  return sorted;
}
