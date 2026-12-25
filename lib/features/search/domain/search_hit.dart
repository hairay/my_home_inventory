/// One search result: the item plus where it lives.
class SearchHit {
  final String itemId;
  final String name;

  /// The node the item is directly stored in.
  final String nodeId;

  /// Human-readable breadcrumb of the location, e.g. `書房 / 書櫃`.
  final String locationPath;

  /// 所有作用中批次的數量總和（無批次時為 0；P2-5 擴充，與容器內容頁
  /// `ItemSummary.totalQuantity` 同一聚合規則）。
  final double totalQuantity;

  /// quantity > 0 的作用中批次中的最早到期日；沒有任何此類批次時為
  /// null（P2-5 擴充；搜尋結果列的到期徽章以此判定）。
  final DateTime? earliestExpiry;

  /// 物品自訂的到期提醒天數（`items.remind_days_before`）；未設定時為
  /// null（呼叫端以 `kDefaultRemindDaysBefore` 為預設，見
  /// `expiryStatusForItem`）。搜尋結果列的到期徽章以此計算
  /// 「N 天後到期」。
  final int? remindDaysBefore;

  const SearchHit({
    required this.itemId,
    required this.name,
    required this.nodeId,
    required this.locationPath,
    this.totalQuantity = 0,
    this.earliestExpiry,
    this.remindDaysBefore,
  });

  @override
  String toString() =>
      'SearchHit(itemId: $itemId, name: $name, nodeId: $nodeId, '
      'locationPath: $locationPath, totalQuantity: $totalQuantity, '
      'earliestExpiry: $earliestExpiry, remindDaysBefore: $remindDaysBefore)';
}
