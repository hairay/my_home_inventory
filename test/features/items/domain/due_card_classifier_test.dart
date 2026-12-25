import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/items/domain/due_card_classifier.dart';

/// `classifyDueLots` 邊界與排序測試：過期／快到期判定（昨天、今天、
/// 今天+N、今天+N+1）、物品自訂提醒天數與預設 3 天、排序規則與空清單。
/// 「今天」固定為 2026-01-15（UTC 日曆日）。
void main() {
  final DateTime today = DateTime.utc(2026, 1, 15);

  Item item({String id = 'item-1', String name = '鮮奶', int? remindDays}) {
    return Item(
      id: id,
      nodeId: 'node-1',
      name: name,
      currency: 'TWD',
      remindDaysBefore: remindDays,
      updatedAt: 0,
    );
  }

  DueLotCandidate candidate({
    required DateTime expiry,
    String itemId = 'item-1',
    String itemName = '鮮奶',
    int? remindDays,
    String lotId = 'lot-1',
  }) {
    return DueLotCandidate(
      item: item(id: itemId, name: itemName, remindDays: remindDays),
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

  group('邊界判定（預設門檻 3 天）', () {
    test('昨天（-1）→ 已過期；今天（0）與今天+3 → 快到期；今天+4 → 排除', () {
      final List<DueLotCard> cards = classifyDueLots(<DueLotCandidate>[
        candidate(expiry: DateTime.utc(2026, 1, 14), lotId: 'lot-yesterday'),
        candidate(expiry: DateTime.utc(2026, 1, 15), lotId: 'lot-today'),
        candidate(expiry: DateTime.utc(2026, 1, 18), lotId: 'lot-plus3'),
        candidate(expiry: DateTime.utc(2026, 1, 19), lotId: 'lot-plus4'),
      ], now: today);

      expect(cards, hasLength(3));
      final Map<String, DueLotCard> byLot = <String, DueLotCard>{
        for (final DueLotCard card in cards) card.candidate.lot.id: card,
      };
      expect(byLot['lot-yesterday']!.kind, DueKind.expired);
      expect(byLot['lot-yesterday']!.daysUntil, -1);
      expect(byLot['lot-today']!.kind, DueKind.expiringSoon);
      expect(byLot['lot-today']!.daysUntil, 0);
      expect(byLot['lot-plus3']!.kind, DueKind.expiringSoon);
      expect(byLot['lot-plus3']!.daysUntil, 3);
      expect(byLot.containsKey('lot-plus4'), isFalse);
    });

    test('物品自訂提醒天數優先於預設值', () {
      // remindDays = 7：今天+7 納入、今天+8 排除。
      final List<DueLotCard> seven = classifyDueLots(<DueLotCandidate>[
        candidate(
          expiry: DateTime.utc(2026, 1, 22),
          remindDays: 7,
          lotId: 'lot-7',
        ),
        candidate(
          expiry: DateTime.utc(2026, 1, 23),
          remindDays: 7,
          lotId: 'lot-8',
        ),
      ], now: today);
      expect(seven, hasLength(1));
      expect(seven.single.candidate.lot.id, 'lot-7');
      expect(seven.single.kind, DueKind.expiringSoon);
      expect(seven.single.daysUntil, 7);

      // remindDays = 1：今天+1 納入、今天+2 排除。
      final List<DueLotCard> one = classifyDueLots(<DueLotCandidate>[
        candidate(
          expiry: DateTime.utc(2026, 1, 16),
          remindDays: 1,
          lotId: 'lot-1',
        ),
        candidate(
          expiry: DateTime.utc(2026, 1, 17),
          remindDays: 1,
          lotId: 'lot-2',
        ),
      ], now: today);
      expect(one, hasLength(1));
      expect(one.single.candidate.lot.id, 'lot-1');
      expect(one.single.daysUntil, 1);
    });
  });

  group('排序', () {
    test('已過期在前（越早到期越前）、快到期在後（越近越前）', () {
      final List<DueLotCard> cards = classifyDueLots(<DueLotCandidate>[
        candidate(expiry: DateTime.utc(2026, 1, 18), lotId: 'soon-3'),
        candidate(expiry: DateTime.utc(2026, 1, 16), lotId: 'soon-1'),
        candidate(expiry: DateTime.utc(2026, 1, 13), lotId: 'expired-2'),
        candidate(expiry: DateTime.utc(2026, 1, 10), lotId: 'expired-5'),
      ], now: today);

      expect(
        cards.map((DueLotCard card) => card.candidate.lot.id),
        orderedEquals(<String>['expired-5', 'expired-2', 'soon-1', 'soon-3']),
      );
    });

    test('同到期日以物品名稱、物品 id 收尾', () {
      // 名稱以 UTF-16 碼序比較：'A物品' < 'B物品'。
      final List<DueLotCard> byName = classifyDueLots(<DueLotCandidate>[
        candidate(
          expiry: DateTime.utc(2026, 1, 14),
          itemName: 'B物品',
          itemId: 'item-b',
          lotId: 'lot-b',
        ),
        candidate(
          expiry: DateTime.utc(2026, 1, 14),
          itemName: 'A物品',
          itemId: 'item-a',
          lotId: 'lot-a',
        ),
      ], now: today);
      expect(
        byName.map((DueLotCard card) => card.candidate.item.id),
        orderedEquals(<String>['item-a', 'item-b']),
      );

      final List<DueLotCard> byId = classifyDueLots(<DueLotCandidate>[
        candidate(
          expiry: DateTime.utc(2026, 1, 14),
          itemName: '同名',
          itemId: 'item-2',
          lotId: 'lot-2',
        ),
        candidate(
          expiry: DateTime.utc(2026, 1, 14),
          itemName: '同名',
          itemId: 'item-1',
          lotId: 'lot-1',
        ),
      ], now: today);
      expect(
        byId.map((DueLotCard card) => card.candidate.item.id),
        orderedEquals(<String>['item-1', 'item-2']),
      );

      // 同物品同日兩批次：以批次 id 收尾（順序完全穩定）。
      final List<DueLotCard> byLotId = classifyDueLots(<DueLotCandidate>[
        candidate(
          expiry: DateTime.utc(2026, 1, 14),
          itemId: 'item-1',
          itemName: '鮮奶',
          lotId: 'lot-b',
        ),
        candidate(
          expiry: DateTime.utc(2026, 1, 14),
          itemId: 'item-1',
          itemName: '鮮奶',
          lotId: 'lot-a',
        ),
      ], now: today);
      expect(
        byLotId.map((DueLotCard card) => card.candidate.lot.id),
        orderedEquals(<String>['lot-a', 'lot-b']),
      );
    });
  });

  test('空清單 → 空結果', () {
    expect(classifyDueLots(const <DueLotCandidate>[], now: today), isEmpty);
  });
}
