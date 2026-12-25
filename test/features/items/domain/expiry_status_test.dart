import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';

/// 以固定「今天」測試效期判定（PRD：到期日 < 今天 → expired；今天 ≤
/// 到期日 ≤ 今天 + remindDays → expiringSoon；其餘 fresh；null → none）。
void main() {
  final DateTime now = DateTime.utc(2026, 1, 15);

  group('expiryStatus', () {
    test('null 到期日 → none（不顯示徽章）', () {
      expect(
        expiryStatus(
          expiryDate: null,
          now: now,
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.none,
      );
    });

    test('到期日早於今天 → expired', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 14),
          now: now,
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.expired,
      );
    });

    test('今天到期（daysUntil == 0）→ expiringSoon 而非 expired', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 15),
          now: now,
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.expiringSoon,
      );
    });

    test('門檻當天（daysUntil == remindDaysBefore）→ expiringSoon', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 18), // now + 3 天
          now: now,
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.expiringSoon,
      );
    });

    test('門檻外（daysUntil == remindDaysBefore + 1）→ fresh', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 19), // now + 4 天
          now: now,
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.fresh,
      );
    });

    test('自訂門檻生效（remind 1：2 天後 → fresh）', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 17),
          now: now,
          remindDaysBefore: 1,
        ),
        ExpiryStatus.fresh,
      );
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 16),
          now: now,
          remindDaysBefore: 1,
        ),
        ExpiryStatus.expiringSoon,
      );
    });

    test('時刻不影響判定：到期日當天深夜查詢仍為 expiringSoon', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2026, 1, 15),
          now: DateTime.utc(2026, 1, 15, 23, 59),
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.expiringSoon,
      );
    });
  });

  group('daysUntil', () {
    test('同日為 0、次日為 1、昨日為 -1', () {
      expect(daysUntil(DateTime.utc(2026, 1, 15), now), 0);
      expect(daysUntil(DateTime.utc(2026, 1, 16), now), 1);
      expect(daysUntil(DateTime.utc(2026, 1, 14), now), -1);
    });

    test('閏年邊界：2028-02-28 → 2028-02-29 為 1 天', () {
      expect(
        daysUntil(DateTime.utc(2028, 2, 29), DateTime.utc(2028, 2, 28)),
        1,
      );
    });

    test('閏年邊界：2028-02-29 → 2028-03-01 為 1 天（閏日只到一次）', () {
      expect(daysUntil(DateTime.utc(2028, 3, 1), DateTime.utc(2028, 2, 29)), 1);
    });

    test('閏年：到期日 2028-02-29、今天 2028-03-01 → 已過期', () {
      expect(
        expiryStatus(
          expiryDate: DateTime.utc(2028, 2, 29),
          now: DateTime.utc(2028, 3, 1),
          remindDaysBefore: kDefaultRemindDaysBefore,
        ),
        ExpiryStatus.expired,
      );
    });

    test('非閏年：2 月 28 日到 3 月 1 日跨 1 天（無 2/29）', () {
      expect(daysUntil(DateTime.utc(2027, 3, 1), DateTime.utc(2027, 2, 28)), 1);
    });
  });

  group('expiryStatusForItem', () {
    test('物品自訂門檻優先於預設', () {
      // daysUntil == 2：預設門檻 3 → expiringSoon；自訂 1 → fresh。
      expect(
        expiryStatusForItem(
          expiryDate: DateTime.utc(2026, 1, 17),
          now: now,
          itemRemindDaysBefore: 1,
        ),
        ExpiryStatus.fresh,
      );
    });

    test('物品未設定門檻時退回預設 3', () {
      expect(
        expiryStatusForItem(
          expiryDate: DateTime.utc(2026, 1, 18),
          now: now,
          itemRemindDaysBefore: null,
        ),
        ExpiryStatus.expiringSoon,
      );
    });
  });

  test('kDefaultRemindDaysBefore 為 3（PRD 預設）', () {
    expect(kDefaultRemindDaysBefore, 3);
  });
}
