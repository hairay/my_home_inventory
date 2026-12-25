import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';

/// 把 `nodeActionsProvider` 動作拋出的例外轉為使用者可讀的 SnackBar 訊息
/// （不靜默：未知例外顯示通用失敗訊息，細節保留在 AsyncError state）。
String nodeActionErrorMessage(Object error) {
  if (error is InvalidMoveException) {
    return error.message;
  }
  if (error is EntityNotFoundException) {
    return '項目已不存在，可能已被刪除';
  }
  if (error is ArgumentError) {
    final Object? message = error.message;
    if (message != null) {
      return message.toString();
    }
  }
  return '操作失敗，請再試一次';
}
