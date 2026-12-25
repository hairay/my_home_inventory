import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/reminders/domain/next_fire_time.dart';

/// `nextFireTime` 的邊界測試：07:59／08:00／08:01／23:59、跨日、
/// 跨月（1/31 → 2/1）、跨年（12/31 → 1/1）。
///
/// 「今天／明天」以 `now` 自身的日曆日計算（與 `calendarDate` 同一語意），
/// 結果保留 `now` 的時區旗標：測試一律以 UTC instant 注入，斷言不依賴
/// 執行環境時區。
///
/// 邊界語意：`now` **正好等於**提醒時刻視為「已過」→ 排明天（排一個
/// 「此刻」的鬧鐘會立即觸發；當日通知由先前排程負責）。
void main() {
  group('同日邊界（設定 08:00，本地語意以 UTC 模擬）', () {
    test('07:59 → 今天 08:00', () {
      final DateTime fire = nextFireTime(
        now: DateTime.utc(2026, 1, 15, 7, 59),
        hour: 8,
        minute: 0,
      );
      expect(fire, DateTime.utc(2026, 1, 15, 8, 0));
    });

    test('08:00（此刻正是提醒時刻）→ 明天 08:00', () {
      final DateTime fire = nextFireTime(
        now: DateTime.utc(2026, 1, 15, 8, 0),
        hour: 8,
        minute: 0,
      );
      expect(fire, DateTime.utc(2026, 1, 16, 8, 0));
    });

    test('08:01 → 明天 08:00', () {
      final DateTime fire = nextFireTime(
        now: DateTime.utc(2026, 1, 15, 8, 1),
        hour: 8,
        minute: 0,
      );
      expect(fire, DateTime.utc(2026, 1, 16, 8, 0));
    });

    test('23:59 → 明天 08:00', () {
      final DateTime fire = nextFireTime(
        now: DateTime.utc(2026, 1, 15, 23, 59),
        hour: 8,
        minute: 0,
      );
      expect(fire, DateTime.utc(2026, 1, 16, 8, 0));
    });

    test('00:00 → 今天 08:00（同日較早時刻）', () {
      final DateTime fire = nextFireTime(
        now: DateTime.utc(2026, 1, 15, 0, 0),
        hour: 8,
        minute: 0,
      );
      expect(fire, DateTime.utc(2026, 1, 15, 8, 0));
    });
  });

  group('分鐘層級的時刻', () {
    test('07:14、設定 07:15 → 今天 07:15；07:16 → 明天 07:15', () {
      expect(
        nextFireTime(
          now: DateTime.utc(2026, 3, 10, 7, 14),
          hour: 7,
          minute: 15,
        ),
        DateTime.utc(2026, 3, 10, 7, 15),
      );
      expect(
        nextFireTime(
          now: DateTime.utc(2026, 3, 10, 7, 16),
          hour: 7,
          minute: 15,
        ),
        DateTime.utc(2026, 3, 11, 7, 15),
      );
    });
  });

  group('跨日／跨月／跨年', () {
    test('跨日：1/15 22:00 → 1/16 08:00', () {
      expect(
        nextFireTime(now: DateTime.utc(2026, 1, 15, 22, 0), hour: 8, minute: 0),
        DateTime.utc(2026, 1, 16, 8, 0),
      );
    });

    test('跨月：1/31 23:00 → 2/1 08:00', () {
      expect(
        nextFireTime(now: DateTime.utc(2026, 1, 31, 23, 0), hour: 8, minute: 0),
        DateTime.utc(2026, 2, 1, 8, 0),
      );
    });

    test('跨年：12/31 23:59 → 明年 1/1 08:00', () {
      expect(
        nextFireTime(
          now: DateTime.utc(2026, 12, 31, 23, 59),
          hour: 8,
          minute: 0,
        ),
        DateTime.utc(2027, 1, 1, 8, 0),
      );
    });

    test('閏年：2/28 23:00 → 2/29 08:00（2028 為閏年）', () {
      expect(
        nextFireTime(now: DateTime.utc(2028, 2, 28, 23, 0), hour: 8, minute: 0),
        DateTime.utc(2028, 2, 29, 8, 0),
      );
    });
  });

  group('時區旗標保留', () {
    test('本地（非 UTC）instant → 本地日曆結果', () {
      final DateTime now = DateTime(2026, 1, 15, 7, 59); // 本地時區。
      final DateTime fire = nextFireTime(now: now, hour: 8, minute: 0);
      expect(fire.isUtc, isFalse);
      expect(fire.year, 2026);
      expect(fire.month, 1);
      expect(fire.day, 15);
      expect(fire.hour, 8);
      expect(fire.minute, 0);
    });

    test('UTC instant → UTC 日曆結果', () {
      final DateTime fire = nextFireTime(
        now: DateTime.utc(2026, 1, 15, 7, 59),
        hour: 8,
        minute: 0,
      );
      expect(fire.isUtc, isTrue);
    });
  });

  group('輸入邊界', () {
    test('00:00 與 23:59 的提醒時間皆可', () {
      expect(
        nextFireTime(
          now: DateTime.utc(2026, 1, 15, 9, 0),
          hour: 23,
          minute: 59,
        ),
        DateTime.utc(2026, 1, 15, 23, 59),
      );
      expect(
        nextFireTime(now: DateTime.utc(2026, 1, 15, 9, 0), hour: 0, minute: 0),
        DateTime.utc(2026, 1, 16, 0, 0),
      );
    });
  });
}
