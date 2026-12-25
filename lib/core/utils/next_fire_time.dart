/// 每日提醒的下次觸發時刻（純函式；PRD v1.3「每日彙整到期推播」）。
///
/// 排程語意：於 App 啟動／回前景／設定變更時**重排**每日通知，內容
/// （彙整摘要）與觸發日都以重排當下的時鐘計算。純邏輯、不觸碰時鐘
/// 以外的任何依賴；`now` 一律由呼叫端注入（`clockProvider`），禁止
/// `DateTime.now()`。
library;

/// 計算下次觸發時刻：今日或次日 [hour]:[minute]（`now` 的日曆日內尚未
/// 過該時刻 → 今天；否則明天）。
///
/// * 「尚未過」以嚴格 `isAfter` 判定：`now` **正好等於**提醒時刻視為
///   「已過」→ 排明天。排一個「此刻」的鬧鐘會立即觸發（非精確鬧鐘
///   更是如此），且當日通知應由先前的排程負責，因此此刻重排指向隔日。
/// * 「明天」以 `now` 的年月日元件 +1 建構：跨日／跨月／跨年／閏年由
///   DateTime 的元件溢位正規化保證（1/31 → 2/1、12/31 → 1/1、2/28 →
///   閏年 2/29）。
/// * 保留 [now] 的時區旗標（與 `calendarDate` 同一語意）：本地 instant
///   → 本地時刻；UTC instant（測試注入）→ UTC 時刻，結果不依賴執行
///   環境的時區。
DateTime nextFireTime({
  required DateTime now,
  required int hour,
  required int minute,
}) {
  assert(hour >= 0 && hour <= 23, 'hour 必須介於 0–23');
  assert(minute >= 0 && minute <= 59, 'minute 必須介於 0–59');
  final DateTime candidate = _at(
    now,
    now.year,
    now.month,
    now.day,
    hour,
    minute,
  );
  if (candidate.isAfter(now)) {
    return candidate;
  }
  return _at(now, now.year, now.month, now.day + 1, hour, minute);
}

/// [now] 同時區（旗標）下，[year]-[month]-[day] 的 [hour]:[minute]；
/// [now] 僅用於判斷 UTC 旗標。
DateTime _at(DateTime now, int year, int month, int day, int hour, int minute) {
  if (now.isUtc) {
    return DateTime.utc(year, month, day, hour, minute);
  }
  return DateTime(year, month, day, hour, minute);
}
