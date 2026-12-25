import 'package:my_home_inventory/core/constants.dart';

/// 批次效期狀態（相對於「今天」與提醒門檻；PRD §3.3 容器內容頁的
/// 到期徽章與首頁待辦卡片共用同一判定規則）。
enum ExpiryStatus {
  /// 無到期日（不顯示徽章）。
  none,

  /// 到期日早於今天（已過期）。
  expired,

  /// 今天 ≤ 到期日 ≤ 今天 + 提醒門檻（快到期）。
  expiringSoon,

  /// 門檻之外的有效批次。
  fresh,
}

/// 判斷 [expiryDate] 相對於 [now] 的效期狀態。
///
/// * `expiryDate` 為 null → [ExpiryStatus.none]。
/// * 到期日 < 今天 → [ExpiryStatus.expired]。
/// * 今天 ≤ 到期日 ≤ 今天 + [remindDaysBefore] →
///   [ExpiryStatus.expiringSoon]（到期當天即為快到期）。
/// * 其餘 → [ExpiryStatus.fresh]。
///
/// 日期比較以「日曆日」為單位（忽略時刻與時區位移），使「今天到期」
/// 在任何時刻查詢下都歸為 [ExpiryStatus.expiringSoon] 而非 expired。
ExpiryStatus expiryStatus({
  required DateTime? expiryDate,
  required DateTime now,
  required int remindDaysBefore,
}) {
  final DateTime? date = expiryDate;
  if (date == null) {
    return ExpiryStatus.none;
  }
  final int days = daysUntil(date, now);
  if (days < 0) {
    return ExpiryStatus.expired;
  }
  if (days <= remindDaysBefore) {
    return ExpiryStatus.expiringSoon;
  }
  return ExpiryStatus.fresh;
}

/// [expiry] 與 [now] 相差幾個日曆日（expiry 較晚為正、當天為 0、
/// 早已過為負）。跨閏年閏日的日界由 `DateTime.utc` 的曆法計算保證。
int daysUntil(DateTime expiry, DateTime now) {
  final DateTime expiryDay = DateTime.utc(
    expiry.year,
    expiry.month,
    expiry.day,
  );
  final DateTime today = DateTime.utc(now.year, now.month, now.day);
  return expiryDay.difference(today).inDays;
}

/// 以物品自訂門檻優先、未設定時退回預設門檻，計算效期狀態。
///
/// 方便呼叫端不必各自處理 `remind_days_before` 為 null 的情況。
ExpiryStatus expiryStatusForItem({
  required DateTime? expiryDate,
  required DateTime now,
  required int? itemRemindDaysBefore,
}) {
  return expiryStatus(
    expiryDate: expiryDate,
    now: now,
    remindDaysBefore: itemRemindDaysBefore ?? kDefaultRemindDaysBefore,
  );
}
