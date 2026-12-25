import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/model/reminder_settings.dart';

/// `ReminderSettings` 的模型語意（預設值、copyWith、==／hashCode／
/// toString、時間標籤）。
void main() {
  test('預設：每日 08:00 啟用；fallback 同為預設值', () {
    const ReminderSettings settings = ReminderSettings();
    expect(settings.enabled, isTrue);
    expect(settings.hour, 8);
    expect(settings.minute, 0);
    expect(settings, equals(ReminderSettings.fallback));
  });

  test('copyWith：只覆寫指定的欄位，其餘沿用', () {
    const ReminderSettings base = ReminderSettings(hour: 21, minute: 45);
    final ReminderSettings off = base.copyWith(enabled: false);
    expect(off.enabled, isFalse);
    expect(off.hour, 21);
    expect(off.minute, 45);
    // 全部參數為 null → 等值的新物件。
    expect(base.copyWith(), equals(base));
  });

  test('== 與 hashCode：三個欄位皆相同才相等', () {
    const ReminderSettings a = ReminderSettings(hour: 9, minute: 30);
    const ReminderSettings b = ReminderSettings(hour: 9, minute: 30);
    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(const ReminderSettings(hour: 9, minute: 31))));
    expect(a, isNot(equals(const ReminderSettings(hour: 10, minute: 30))));
    expect(
      a,
      isNot(
        equals(const ReminderSettings(enabled: false, hour: 9, minute: 30)),
      ),
    );
    expect(a, isNot(equals(Object())));
  });

  test('toString：含啟用狀態與 HH:mm', () {
    expect(
      const ReminderSettings(hour: 8, minute: 5).toString(),
      'ReminderSettings(enabled: true, 8:5)',
    );
  });

  test('timeLabel：24 小時制 HH:mm 補零', () {
    expect(const ReminderSettings().timeLabel, '08:00');
    expect(const ReminderSettings(hour: 0, minute: 7).timeLabel, '00:07');
    expect(const ReminderSettings(hour: 23, minute: 59).timeLabel, '23:59');
  });
}
