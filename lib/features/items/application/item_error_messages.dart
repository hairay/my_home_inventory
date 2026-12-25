import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';

/// 把 `itemActionsProvider`／`quickQuantityProvider`／`tagActionsProvider`
/// 拋出的例外轉為使用者可讀的 SnackBar 訊息（不靜默：未知例外顯示通用
/// 失敗訊息，細節保留在 AsyncError state）。
///
/// * [NoLotAvailableException]：物品沒有任何可用批次 → 引導「新增批次」
///   （物品列依型別再加「新增批次」動作）。
/// * [InvalidQuantityException]：批次存在但數量不合法 → 剩餘數量不足。
/// * [EntityNotFoundException]：依實體型別分流——`Node`（搬移目標已不存在）、
///   `Tag`（標籤已不存在）、其餘（物品／批次）→ 已不存在（可能已被刪除）。
/// * 其餘（含 repository 的 [ArgumentError]）一律顯示通用訊息（m7：
///   表單已在呼叫前自行驗證欄位，到達 repository 的參數錯誤屬程式
///   缺陷，不逐字暴露內部訊息）。
String itemActionErrorMessage(Object error) {
  if (error is NoLotAvailableException) {
    return '尚無批次';
  }
  if (error is InvalidQuantityException) {
    return '批次剩餘數量不足';
  }
  if (error is EntityNotFoundException) {
    return switch (error.entityType) {
      'Node' => '目標位置已不存在，可能已被刪除',
      'Tag' => '標籤已不存在，可能已被刪除',
      _ => '項目已不存在，可能已被刪除',
    };
  }
  return '操作失敗，請再試一次';
}
