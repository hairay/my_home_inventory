import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/items/domain/fefo_selector.dart';

/// FEFO 選批規則（快速 −／＋）的純邏輯測試。
ItemLot _lot(
  String id, {
  required int updatedAt,
  double quantity = 2,
  String? expiry,
}) {
  return ItemLot(
    id: id,
    itemId: 'item-1',
    quantity: quantity,
    expiryDate: expiry,
    expiryNeedsConfirm: false,
    updatedAt: updatedAt,
  );
}

void main() {
  group('pickForConsume（快速 −：最早到期且有庫存）', () {
    test('選最早到期且有庫存的批次', () {
      final ItemLot early = _lot('early', expiry: '2026-06-01', updatedAt: 2);
      final ItemLot lateLot = _lot('late', expiry: '2026-12-31', updatedAt: 1);
      expect(pickForConsume(<ItemLot>[lateLot, early]), same(early));
    });

    test('跳過 0 庫存批次（即使到期日最早）', () {
      final ItemLot empty = _lot(
        'empty',
        expiry: '2026-01-01',
        updatedAt: 1,
        quantity: 0,
      );
      final ItemLot stock = _lot('stock', expiry: '2026-06-01', updatedAt: 2);
      expect(pickForConsume(<ItemLot>[empty, stock]), same(stock));
    });

    test('無到期日的批次排最後（有到期日且有庫存者優先）', () {
      final ItemLot withExpiry = _lot(
        'with',
        expiry: '2026-12-31',
        updatedAt: 1,
      );
      final ItemLot noExpiry = _lot('none', updatedAt: 9);
      expect(pickForConsume(<ItemLot>[noExpiry, withExpiry]), same(withExpiry));
    });

    test('同到期日取 updated_at 最小者（先建者先出）', () {
      final ItemLot older = _lot('older', expiry: '2026-06-01', updatedAt: 1);
      final ItemLot newer = _lot('newer', expiry: '2026-06-01', updatedAt: 5);
      expect(pickForConsume(<ItemLot>[newer, older]), same(older));
    });

    test('皆無到期日時取 updated_at 最小者', () {
      final ItemLot older = _lot('older', updatedAt: 1);
      final ItemLot newer = _lot('newer', updatedAt: 7);
      expect(pickForConsume(<ItemLot>[newer, older]), same(older));
    });

    test('全部 0 庫存 → null（不得自動建立批次）', () {
      final ItemLot empty = _lot(
        'empty',
        expiry: '2026-01-01',
        updatedAt: 1,
        quantity: 0,
      );
      expect(pickForConsume(<ItemLot>[empty]), isNull);
    });

    test('空清單 → null', () {
      expect(pickForConsume(<ItemLot>[]), isNull);
    });
  });

  group('pickForRestock（快速 ＋：無到期日優先，否則最晚到期）', () {
    test('無到期日的批次優先', () {
      final ItemLot withExpiry = _lot(
        'with',
        expiry: '2026-12-31',
        updatedAt: 1,
      );
      final ItemLot noExpiry = _lot('none', updatedAt: 2);
      expect(pickForRestock(<ItemLot>[withExpiry, noExpiry]), same(noExpiry));
    });

    test('皆有到期日時取最晚者', () {
      final ItemLot early = _lot('early', expiry: '2026-06-01', updatedAt: 9);
      final ItemLot lateLot = _lot('late', expiry: '2026-12-31', updatedAt: 1);
      expect(pickForRestock(<ItemLot>[early, lateLot]), same(lateLot));
    });

    test('同到期日取 updated_at 最大者', () {
      final ItemLot older = _lot('older', expiry: '2026-06-01', updatedAt: 1);
      final ItemLot newer = _lot('newer', expiry: '2026-06-01', updatedAt: 5);
      expect(pickForRestock(<ItemLot>[newer, older]), same(newer));
    });

    test('皆無到期日時取 updated_at 最大者', () {
      final ItemLot older = _lot('older', updatedAt: 1);
      final ItemLot newer = _lot('newer', updatedAt: 8);
      expect(pickForRestock(<ItemLot>[newer, older]), same(newer));
    });

    test('空清單 → null（不得自動建立批次）', () {
      expect(pickForRestock(<ItemLot>[]), isNull);
    });
  });
}
