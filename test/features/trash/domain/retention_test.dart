import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/features/trash/domain/retention.dart';

/// `remainingRetentionDays`：`kSoftDeleteRetentionDays - 已過天數`
/// （已過天數以日曆日計）。
void main() {
  group('remainingRetentionDays（UTC 時鐘）', () {
    final DateTime now = DateTime.utc(2026, 1, 15, 8, 30);

    test('刪除當天 → 完整保留期', () {
      expect(
        remainingRetentionDays(
          now: now,
          deletedAt: DateTime.utc(2026, 1, 15, 0, 5),
        ),
        kSoftDeleteRetentionDays,
      );
    });

    test('已過 10 個日曆日 → 剩 20 天（不看時刻）', () {
      // 當天 23:59 刪除、現在 00:01：日曆日差 10 天。
      expect(
        remainingRetentionDays(
          now: DateTime.utc(2026, 1, 15, 0, 1),
          deletedAt: DateTime.utc(2026, 1, 5, 23, 59),
        ),
        20,
      );
      // 當天 00:01 刪除、現在 23:59：同樣是 10 天。
      expect(
        remainingRetentionDays(
          now: DateTime.utc(2026, 1, 15, 23, 59),
          deletedAt: DateTime.utc(2026, 1, 5, 0, 1),
        ),
        20,
      );
    });

    test('保留期最後一天（第 29 天）→ 1；滿 30 天整 → 0', () {
      expect(
        remainingRetentionDays(
          now: now,
          deletedAt: DateTime.utc(2025, 12, 17, 8, 30),
        ),
        1,
      );
      expect(
        remainingRetentionDays(
          now: now,
          deletedAt: DateTime.utc(2025, 12, 16, 8, 30),
        ),
        0,
      );
    });

    test('超過保留期（31 天、未清理的殘留）→ clamp 為 0，不回傳負數', () {
      expect(
        remainingRetentionDays(
          now: now,
          deletedAt: DateTime.utc(2025, 12, 15, 8, 30),
        ),
        0,
      );
    });

    test('跨月／跨年以日曆日計算（2025-12-20 → 2026-01-15 = 26 天 → 剩 4 天）', () {
      expect(
        remainingRetentionDays(
          now: now,
          deletedAt: DateTime.utc(2025, 12, 20, 12, 0),
        ),
        4,
      );
    });
  });

  group('remainingRetentionDays（本地時鐘：以 now 的時區旗標取日曆日）', () {
    test('本地 now 與 UTC deletedAt → 兩邊轉為同一時區再取日曆日', () {
      // now 為本地 2026-01-15 12:00；deletedAt 為「本地 2026-01-05 12:00」
      // 對應的 UTC instant（以 toUtc 取得，測試在任何時區下皆成立）。
      final DateTime now = DateTime(2026, 1, 15, 12, 0);
      final DateTime deletedAt = DateTime(2026, 1, 5, 12, 0).toUtc();

      expect(now.isUtc, isFalse);
      expect(deletedAt.isUtc, isTrue);
      expect(remainingRetentionDays(now: now, deletedAt: deletedAt), 20);
    });
  });
}
