/// 時間戳（epoch 毫秒）的顯示格式工具（純呈現用；資料庫的純日期欄位
/// 一律走 `iso_date.dart`，與本工具無關）。
library;

/// 將 [instant] 以**本地時間**格式化為 `YYYY/MM/DD HH:mm`
/// （24 小時制、月日時分補零）。
///
/// 傳入 UTC instant 時先 `toLocal()`：時間戳的儲存與時區無關，顯示一律
/// 以使用者所在時區呈現。
String formatDateTimeMinute(DateTime instant) {
  final DateTime time = instant.toLocal();
  final String month = time.month.toString().padLeft(2, '0');
  final String day = time.day.toString().padLeft(2, '0');
  final String hour = time.hour.toString().padLeft(2, '0');
  final String minute = time.minute.toString().padLeft(2, '0');
  return '${time.year.toString().padLeft(4, '0')}/$month/$day $hour:$minute';
}

/// 將「日曆日概念」的時刻格式化為 `YYYY/MM/DD HH:mm`（24 小時制、補零；
/// **不做時區轉換**）。
///
/// 與 [formatDateTimeMinute] 的差別：輸入已是以某個日曆（正式環境為
/// 本地日曆；測試注入 UTC 時鐘時為 UTC 日曆）計算出的時刻，如
/// `nextFireTime` 的結果——轉換時區反而會改變日曆日，故依輸入自身的
/// 時區旗標直接取年月日元件呈現。
String formatCalendarDateTime(DateTime instant) {
  final String month = instant.month.toString().padLeft(2, '0');
  final String day = instant.day.toString().padLeft(2, '0');
  final String hour = instant.hour.toString().padLeft(2, '0');
  final String minute = instant.minute.toString().padLeft(2, '0');
  return '${instant.year.toString().padLeft(4, '0')}/$month/$day '
      '$hour:$minute';
}

/// 將時與分格式化為 24 小時制 `HH:mm`（補零）。
String formatHourMinute(int hour, int minute) {
  return '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')}';
}
