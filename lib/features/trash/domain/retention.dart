import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/utils/calendar_date.dart';

/// 軟刪除批次距離永久清除的剩餘天數：
/// `kSoftDeleteRetentionDays - 已過天數`。
///
/// 已過天數以**日曆日**計（刪除日到今天），不看時刻——刪除當天為第 0
/// 天、保留期最後一天回傳 0。兩邊的日曆日皆以 [now] 自身的時區旗標取
/// 年月日元件（見 [calendarDate]）：[deletedAt] 先轉到與 [now] 相同的
/// 時區再取日曆日，正式環境（本地時鐘）即為本地日曆日，不會因時區視角
/// 不同而差一天。
///
/// [now] 為注入時鐘的當下時間（禁止 `DateTime.now()`）。超出保留期的
/// 批次（資料不一致或清理尚未執行）clamp 為 0，不回傳負數。
int remainingRetentionDays({
  required DateTime now,
  required DateTime deletedAt,
}) {
  final DateTime deletedDay = calendarDate(
    now.isUtc ? deletedAt.toUtc() : deletedAt.toLocal(),
  );
  final int elapsedDays = calendarDate(now).difference(deletedDay).inDays;
  return (kSoftDeleteRetentionDays - elapsedDays).clamp(
    0,
    kSoftDeleteRetentionDays,
  );
}
