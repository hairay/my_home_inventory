/// `inventory_logs.action_type` 儲存值 → 使用者可讀的 zh-TW 標籤。
///
/// 對照 `InventoryActionTypeStorage.storageValue`（CHECK 清單見
/// `tables/enums.dart`）；未知值（歷史資料、未來版本新增的動作）一律
/// 回傳原字串，不拋例外、不吞掉資訊。
String logActionLabel(String actionType) {
  return switch (actionType) {
    'CREATE' => '建立',
    'UPDATE' => '更新',
    'MOVE' => '搬移',
    'CONSUME' => '扣減',
    'RESTOCK' => '補貨',
    'ADJUST' => '調整',
    'MERGE' => '合併',
    'SOFT_DELETE' => '刪除',
    'RESTORE' => '還原',
    _ => actionType,
  };
}
