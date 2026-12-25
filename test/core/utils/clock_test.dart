import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/utils/clock.dart';

/// `Clock`／`SystemClock` 的契約測試（`clock.dart` 文件明載）。
void main() {
  group('SystemClock 契約', () {
    test('now() 回傳本地時間（isUtc == false），不得 toUtc()', () {
      // 日曆日（今天／明天）以回傳時間自身的年月日元件計算；若回傳 UTC，
      // UTC+8 的使用者在本地 0–8 點會被誤判為前一天。
      final DateTime now = const SystemClock().now();

      expect(now.isUtc, isFalse);
    });

    test('now() 隨時間推進（後一次呼叫不早於前一次）', () {
      const SystemClock clock = SystemClock();

      final DateTime first = clock.now();
      final DateTime second = clock.now();

      expect(first.isUtc, isFalse);
      expect(second.isUtc, isFalse);
      expect(second.isBefore(first), isFalse);
    });
  });
}
