/// 每日彙整提醒設定（PRD v1.3 §3.8：到期提醒規則）。
///
/// [hour] 與 [minute] 為裝置當地時間的 24 小時制時與分。
library;

import 'package:my_home_inventory/core/utils/date_time_format.dart';

class ReminderSettings {
  /// 建立提醒設定；預設每日 08:00 啟用。
  const ReminderSettings({this.enabled = true, this.hour = 8, this.minute = 0})
    : assert(hour >= 0 && hour <= 23, 'hour 必須介於 0–23'),
      assert(minute >= 0 && minute <= 59, 'minute 必須介於 0–59');

  /// 還原序列化失敗時回退的預設值（每日 08:00 啟用）。
  static const ReminderSettings fallback = ReminderSettings();

  final bool enabled;
  final int hour;
  final int minute;

  /// 提醒時間的 24 小時制顯示（`HH:mm`，補零），如 `08:00`。
  String get timeLabel => formatHourMinute(hour, minute);

  ReminderSettings copyWith({bool? enabled, int? hour, int? minute}) {
    final ReminderSettings self = this;
    return ReminderSettings(
      enabled: enabled ?? self.enabled,
      hour: hour ?? self.hour,
      minute: minute ?? self.minute,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ReminderSettings &&
        other.enabled == enabled &&
        other.hour == hour &&
        other.minute == minute;
  }

  @override
  int get hashCode => Object.hash(enabled, hour, minute);

  @override
  String toString() => 'ReminderSettings(enabled: $enabled, $hour:$minute)';
}
