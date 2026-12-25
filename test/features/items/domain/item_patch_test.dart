import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/items/domain/item_patch.dart';

/// `ItemPatch` 的 present／absent 語意：預設全 absent（isEmpty）、
/// 指定欄位後非空、`Value(null)` 為「清空」而非「不變更」。
void main() {
  test('預設建構：所有欄位 absent、isEmpty 為 true', () {
    const ItemPatch patch = ItemPatch();
    expect(patch.isEmpty, isTrue);
    expect(patch.name.present, isFalse);
    expect(patch.notes.present, isFalse);
    expect(patch.barcode.present, isFalse);
    expect(patch.unit.present, isFalse);
    expect(patch.url.present, isFalse);
    expect(patch.loanedTo.present, isFalse);
    expect(patch.minQuantity.present, isFalse);
    expect(patch.remindDaysBefore.present, isFalse);
    expect(patch.warrantyDate.present, isFalse);
    expect(patch.loanedDate.present, isFalse);
  });

  test('任一欄位 present → isEmpty 為 false', () {
    const ItemPatch nameOnly = ItemPatch(name: Value('新名稱'));
    expect(nameOnly.isEmpty, isFalse);
    expect(nameOnly.name.present, isTrue);
    expect(nameOnly.name.value, '新名稱');

    const ItemPatch remindOnly = ItemPatch(remindDaysBefore: Value(7));
    expect(remindOnly.isEmpty, isFalse);
    expect(remindOnly.remindDaysBefore.value, 7);

    final ItemPatch warrantyOnly = ItemPatch(
      warrantyDate: Value(DateTime.utc(2027, 5, 1)),
    );
    expect(warrantyOnly.isEmpty, isFalse);
    expect(warrantyOnly.warrantyDate.value, DateTime.utc(2027, 5, 1));
  });

  test('Value(null) 為 present（清空語意）→ isEmpty 為 false', () {
    const ItemPatch clearNotes = ItemPatch(notes: Value<String?>(null));
    expect(clearNotes.isEmpty, isFalse);
    expect(clearNotes.notes.present, isTrue);
    expect(clearNotes.notes.value, isNull);

    const ItemPatch clearLoan = ItemPatch(loanedTo: Value<String?>(null));
    expect(clearLoan.isEmpty, isFalse);
    expect(clearLoan.loanedTo.value, isNull);

    const ItemPatch clearMin = ItemPatch(minQuantity: Value<double?>(null));
    expect(clearMin.isEmpty, isFalse);

    const ItemPatch clearWarranty = ItemPatch(
      warrantyDate: Value<DateTime?>(null),
    );
    expect(clearWarranty.isEmpty, isFalse);
    expect(clearWarranty.warrantyDate.value, isNull);
  });

  test('多欄位同時修改 → 只有指定欄位 present', () {
    const ItemPatch patch = ItemPatch(
      name: Value('潛水相機'),
      barcode: Value<String?>(null),
      url: Value('https://example.com'),
    );
    expect(patch.isEmpty, isFalse);
    expect(patch.name.present, isTrue);
    expect(patch.barcode.present, isTrue);
    expect(patch.barcode.value, isNull);
    expect(patch.url.present, isTrue);
    // 未指定欄位仍為 absent。
    expect(patch.notes.present, isFalse);
    expect(patch.unit.present, isFalse);
    expect(patch.loanedDate.present, isFalse);
  });
}
