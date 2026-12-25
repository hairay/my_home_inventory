/// 搜尋結果的到期狀態篩選（三選一；PRD §3 頁面 7「搜尋與篩選頁」）。
enum ExpiryFilter {
  /// 不限（全部）。
  any,

  /// 已過期：有庫存批次的最早到期日早於今天。無到期日的物品不屬於
  /// 此狀態。
  expired,

  /// 快到期：最早到期日介於「今天」與「今天＋提醒天數」（含端點）之間；
  /// 提醒天數以物品自訂 `remind_days_before` 優先，未設定時用
  /// `kDefaultRemindDaysBefore`（core/constants.dart）。無到期日的物品
  /// 不屬於此狀態。
  expiringSoon,
}

/// 搜尋頁的篩選條件（P2-5；已儲存篩選器屬 P3）。
///
/// 不可變值物件：與查詢字串任意組合，由 repository 套用為單一 SQL 的
/// WHERE 條件。[isActive] 為 true 代表至少有一個作用中條件；
/// [activeConditionCount] 計算作用中條件數（標籤集合不論勾選幾個皆算
/// 1 個條件），供篩選按鈕的數量徽章顯示。
class ItemFilter {
  /// 到期狀態篩選。
  final ExpiryFilter expiry;

  /// 只顯示低庫存：`min_quantity` 非 null 且作用中批次總量 ≤ 門檻。
  final bool lowStockOnly;

  /// 標籤篩選（any-of）：物品帶有其中任一標籤即符合。
  final Set<String> tagIds;

  /// 位置篩選：指定節點的子樹（含節點本身，以 `material_path` 前綴比
  /// 對）；null = 全部位置。
  final String? locationNodeId;

  const ItemFilter({
    this.expiry = ExpiryFilter.any,
    this.lowStockOnly = false,
    this.tagIds = const <String>{},
    this.locationNodeId,
  });

  /// 未指定的欄位保持不變；`locationNodeId: null` 可明確清除位置條件
  /// （與「未指定」以 [_unset] sentinel 區分）。
  ItemFilter copyWith({
    ExpiryFilter? expiry,
    bool? lowStockOnly,
    Set<String>? tagIds,
    Object? locationNodeId = _unset,
  }) {
    return ItemFilter(
      expiry: expiry ?? this.expiry,
      lowStockOnly: lowStockOnly ?? this.lowStockOnly,
      tagIds: tagIds ?? this.tagIds,
      locationNodeId: identical(locationNodeId, _unset)
          ? this.locationNodeId
          : locationNodeId as String?,
    );
  }

  /// 至少有一個作用中條件（查詢字串是否為空由呼叫端另行判斷）。
  bool get isActive =>
      expiry != ExpiryFilter.any ||
      lowStockOnly ||
      tagIds.isNotEmpty ||
      locationNodeId != null;

  /// 作用中條件數（到期狀態／低庫存／標籤／位置各算 1）。
  int get activeConditionCount =>
      (expiry != ExpiryFilter.any ? 1 : 0) +
      (lowStockOnly ? 1 : 0) +
      (tagIds.isNotEmpty ? 1 : 0) +
      (locationNodeId != null ? 1 : 0);

  static const Object _unset = Object();

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ItemFilter &&
        other.expiry == expiry &&
        other.lowStockOnly == lowStockOnly &&
        other.locationNodeId == locationNodeId &&
        other.tagIds.length == tagIds.length &&
        other.tagIds.containsAll(tagIds);
  }

  @override
  int get hashCode => Object.hash(
    expiry,
    lowStockOnly,
    locationNodeId,
    Object.hashAllUnordered(tagIds),
  );

  @override
  String toString() =>
      'ItemFilter(expiry: $expiry, lowStockOnly: $lowStockOnly, '
      'tagIds: $tagIds, locationNodeId: $locationNodeId)';
}
