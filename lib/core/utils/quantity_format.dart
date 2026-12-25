/// 數量顯示格式：整數值不顯示小數（`2` → `'2'`），小數保留原值
/// （`2.5` → `'2.5'`）。批次數量欄位為 REAL（可為 0.5 等），UI 顯示
/// 以此統一，避免「2.0」殘留小數點。
library;

/// 格式化庫存數量為使用者可讀字串。
String formatQuantity(double quantity) {
  if (quantity == quantity.roundToDouble()) {
    return quantity.round().toString();
  }
  return quantity.toString();
}
