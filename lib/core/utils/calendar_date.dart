/// 純曆法日期工具（DATABASE_DESIGN.md：時間格式）。
///
/// 「今天／明天」等日曆日一律以**時鐘回傳時間自身的年月日元件**計算，
/// 不得 `toUtc()` 後再截斷——`SystemClock.now()` 回傳本地時間，先轉 UTC
/// 會使 UTC+8 的使用者在本地 0–8 點間被誤判為前一天（過期判定、
/// 「明天再提醒」的目標日）。epoch 毫秒時間戳的儲存與時區無關，不受
/// 本工具影響。
library;

/// 取 [instant] 的日曆日（年月日、當日 00:00），保留其時區旗標：
/// UTC instant → UTC 00:00、本地 instant → 本地 00:00。
///
/// 只取年月日元件、不改變時區視角，使「今天」以使用者所在時區的
/// 日曆計算。
DateTime calendarDate(DateTime instant) {
  if (instant.isUtc) {
    return DateTime.utc(instant.year, instant.month, instant.day);
  }
  return DateTime(instant.year, instant.month, instant.day);
}

/// [date] 的次一日曆日（00:00；曆法加一，跨月／跨年／閏年由 DateTime
/// 元件溢位正規化保證）。
DateTime nextCalendarDate(DateTime date) {
  return calendarDate(DateTime(date.year, date.month, date.day + 1));
}
