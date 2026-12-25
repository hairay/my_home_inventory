import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/reminders/domain/digest_composer.dart';

/// `composeDigest` 的計數測試：過期／快到期依 [DueKind] 計數、低庫存
/// 直接計數；空清單與混合情境。測試以 UTC instant 建構候選（旗標保留
/// 語意下即 UTC 日曆日）。
void main() {
  DueLotCandidate candidate({
    required DateTime expiry,
    required DueKind kind,
    String lotId = 'lot-1',
    String itemId = 'item-1',
  }) {
    return DueLotCandidate(
      item: Item(
        id: itemId,
        nodeId: 'node-1',
        name: '物品',
        currency: 'TWD',
        updatedAt: 0,
      ),
      lot: ItemLot(
        id: lotId,
        itemId: itemId,
        quantity: 1,
        expiryDate: formatIsoDate(expiry),
        expiryNeedsConfirm: false,
        updatedAt: 0,
      ),
      expiryDate: expiry,
    );
  }

  DueLotCard card({required DueKind kind, required String lotId}) {
    return DueLotCard(
      candidate: candidate(
        expiry: kind == DueKind.expired
            ? DateTime.utc(2026, 1, 14)
            : DateTime.utc(2026, 1, 16),
        kind: kind,
        lotId: lotId,
      ),
      kind: kind,
      daysUntil: kind == DueKind.expired ? -1 : 1,
    );
  }

  LowStockItem lowStock(String itemId) {
    return LowStockItem(
      item: Item(
        id: itemId,
        nodeId: 'node-1',
        name: '低庫存物品',
        currency: 'TWD',
        minQuantity: 1,
        updatedAt: 0,
      ),
      totalQuantity: 0,
      minQuantity: 1,
    );
  }

  test('空清單 → 三項皆為 0', () {
    final DigestSummary digest = composeDigest(
      dueLots: const <DueLotCard>[],
      lowStockItems: const <LowStockItem>[],
    );
    expect(
      digest,
      equals(
        const DigestSummary(
          expiredCount: 0,
          expiringCount: 0,
          lowStockCount: 0,
        ),
      ),
    );
  });

  test('混合：過期 2、快到期 3、低庫存 1', () {
    final DigestSummary digest = composeDigest(
      dueLots: <DueLotCard>[
        card(kind: DueKind.expired, lotId: 'e1'),
        card(kind: DueKind.expired, lotId: 'e2'),
        card(kind: DueKind.expiringSoon, lotId: 's1'),
        card(kind: DueKind.expiringSoon, lotId: 's2'),
        card(kind: DueKind.expiringSoon, lotId: 's3'),
      ],
      lowStockItems: <LowStockItem>[lowStock('ls1')],
    );
    expect(digest.expiredCount, 2);
    expect(digest.expiringCount, 3);
    expect(digest.lowStockCount, 1);
  });

  test('只有過期、只有快到期、只有低庫存的單一類別情境', () {
    expect(
      composeDigest(
        dueLots: <DueLotCard>[card(kind: DueKind.expired, lotId: 'e1')],
        lowStockItems: const <LowStockItem>[],
      ),
      equals(
        const DigestSummary(
          expiredCount: 1,
          expiringCount: 0,
          lowStockCount: 0,
        ),
      ),
    );
    expect(
      composeDigest(
        dueLots: <DueLotCard>[card(kind: DueKind.expiringSoon, lotId: 's1')],
        lowStockItems: const <LowStockItem>[],
      ),
      equals(
        const DigestSummary(
          expiredCount: 0,
          expiringCount: 1,
          lowStockCount: 0,
        ),
      ),
    );
    expect(
      composeDigest(
        dueLots: const <DueLotCard>[],
        lowStockItems: <LowStockItem>[lowStock('ls1'), lowStock('ls2')],
      ),
      equals(
        const DigestSummary(
          expiredCount: 0,
          expiringCount: 0,
          lowStockCount: 2,
        ),
      ),
    );
  });
}
