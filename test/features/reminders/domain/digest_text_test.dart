import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/features/reminders/domain/digest_text.dart';

/// `digestBody` 文案測試：全 0 與混合文案。
void main() {
  test('全為 0 → 今天沒有待辦項目', () {
    expect(
      digestBody(
        const DigestSummary(
          expiredCount: 0,
          expiringCount: 0,
          lowStockCount: 0,
        ),
      ),
      '今天沒有待辦項目',
    );
  });

  test('混合 → 已過期 2 筆 · 快到期 3 筆 · 低庫存 1 項', () {
    expect(
      digestBody(
        const DigestSummary(
          expiredCount: 2,
          expiringCount: 3,
          lowStockCount: 1,
        ),
      ),
      '已過期 2 筆 · 快到期 3 筆 · 低庫存 1 項',
    );
  });

  test('部分為 0 仍列出三個段落（格式固定、易掃讀）', () {
    expect(
      digestBody(
        const DigestSummary(
          expiredCount: 1,
          expiringCount: 0,
          lowStockCount: 0,
        ),
      ),
      '已過期 1 筆 · 快到期 0 筆 · 低庫存 0 項',
    );
    expect(
      digestBody(
        const DigestSummary(
          expiredCount: 0,
          expiringCount: 0,
          lowStockCount: 5,
        ),
      ),
      '已過期 0 筆 · 快到期 0 筆 · 低庫存 5 項',
    );
  });

  test('通知標題常數為「效期提醒」', () {
    expect(kDailyDigestTitle, '效期提醒');
  });
}
