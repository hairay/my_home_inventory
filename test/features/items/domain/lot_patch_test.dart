import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/items/domain/lot_patch.dart';

/// `LotPatch` 的 present／absent 語意（到期日、待確認旗標、單價、
/// 購買日期）。
void main() {
  test('預設建構：所有欄位 absent、isEmpty 為 true', () {
    const LotPatch patch = LotPatch();
    expect(patch.isEmpty, isTrue);
    expect(patch.expiryDate.present, isFalse);
    expect(patch.expiryNeedsConfirm.present, isFalse);
    expect(patch.price.present, isFalse);
    expect(patch.purchaseDate.present, isFalse);
  });

  test('設定欄位（含日期）→ 非 isEmpty 且值正確', () {
    final LotPatch patch = LotPatch(
      expiryDate: Value(DateTime.utc(2026, 6, 1)),
      price: Value(59.5),
    );
    expect(patch.isEmpty, isFalse);
    expect(patch.expiryDate.value, DateTime.utc(2026, 6, 1));
    expect(patch.price.value, 59.5);
    expect(patch.expiryNeedsConfirm.present, isFalse);
    expect(patch.purchaseDate.present, isFalse);
  });

  test('清空欄位（Value(null)）為 present → 非 isEmpty', () {
    const LotPatch clearExpiry = LotPatch(expiryDate: Value<DateTime?>(null));
    expect(clearExpiry.isEmpty, isFalse);
    expect(clearExpiry.expiryDate.present, isTrue);
    expect(clearExpiry.expiryDate.value, isNull);

    const LotPatch clearPrice = LotPatch(price: Value<double?>(null));
    expect(clearPrice.isEmpty, isFalse);
    expect(clearPrice.price.value, isNull);

    const LotPatch clearPurchase = LotPatch(
      purchaseDate: Value<DateTime?>(null),
    );
    expect(clearPurchase.isEmpty, isFalse);
  });

  test('確認旗標（Value<bool>）→ 非 isEmpty', () {
    const LotPatch confirm = LotPatch(expiryNeedsConfirm: Value(false));
    expect(confirm.isEmpty, isFalse);
    expect(confirm.expiryNeedsConfirm.value, isFalse);
  });
}
