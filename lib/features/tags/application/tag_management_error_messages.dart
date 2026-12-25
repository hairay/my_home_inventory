import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';

/// 把 `tagManagementActionsProvider` 拋出的例外轉為使用者可讀的 SnackBar
/// 訊息（不靜默：未知例外顯示通用失敗訊息，細節保留在 AsyncError state）。
///
/// * [EntityNotFoundException]：標籤已不存在（可能已被刪除）。
/// * [ArgumentError]：repository 以此回報「名稱空白」與「同名作用中標籤
///   已存在」；改名對話框已在呼叫前擋下空白名稱，故到達此處的
///   ArgumentError 一律為同名衝突。
/// * 其餘：通用訊息。
String tagManagementErrorMessage(Object error) {
  if (error is EntityNotFoundException) {
    return '標籤已不存在，可能已被刪除';
  }
  if (error is ArgumentError) {
    return '同名標籤已存在';
  }
  return '操作失敗，請再試一次';
}
