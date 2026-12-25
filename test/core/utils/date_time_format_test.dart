import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/utils/date_time_format.dart';

void main() {
  group('formatDateTimeMinute', () {
    test('以本地時間格式化為 YYYY/MM/DD HH:mm（補零）', () {
      // 以本地時間建構輸入，斷言不受執行環境時區影響。
      final DateTime local = DateTime(2026, 1, 5, 8, 7);
      expect(formatDateTimeMinute(local), '2026/01/05 08:07');
    });

    test('UTC instant 先轉本地時間再格式化', () {
      final DateTime local = DateTime(2026, 12, 31, 23, 59);
      expect(formatDateTimeMinute(local.toUtc()), '2026/12/31 23:59');
    });

    test('年份補滿 4 位、秒數不顯示', () {
      expect(
        formatDateTimeMinute(DateTime(999, 2, 3, 4, 5, 6)),
        '0999/02/03 04:05',
      );
    });
  });

  group('formatHourMinute', () {
    test('24 小時制 HH:mm 補零', () {
      expect(formatHourMinute(0, 0), '00:00');
      expect(formatHourMinute(8, 5), '08:05');
      expect(formatHourMinute(23, 59), '23:59');
    });
  });
}
