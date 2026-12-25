import 'package:my_home_inventory/core/database/app_database.dart';

/// 容器內容頁的物品彙整列：物品主檔＋其作用中批次的聚合資訊。
///
/// 由 `ItemRepository.watchItemSummariesInNode` 以 SQL 聚合
/// （LEFT JOIN 作用中 `item_lots`）產生，資料變動後自動發出新值。
final class ItemSummary {
  /// 物品主檔（作用中）。
  final Item item;

  /// 所有作用中批次的數量總和（無批次時為 0）。
  final double totalQuantity;

  /// quantity > 0 的作用中批次中的最早到期日；沒有任何此類批次時為
  /// null（0 庫存批次不參與計算，避免「全用完」的批次殘留舊到期日）。
  final DateTime? earliestExpiry;

  const ItemSummary({
    required this.item,
    required this.totalQuantity,
    required this.earliestExpiry,
  });
}
