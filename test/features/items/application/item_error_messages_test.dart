import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/application/item_error_messages.dart';

/// `itemActionErrorMessage` 的型別分流（覆蓋率補齊）：
/// NoLotAvailable → 尚無批次；InvalidQuantity → 數量不足；
/// EntityNotFound → 已不存在；其餘（含 ArgumentError）→ 通用訊息（m7）。
void main() {
  test('NoLotAvailableException → 「尚無批次」（供無批次情境的頁面級訊息）', () {
    expect(
      itemActionErrorMessage(const NoLotAvailableException('沒有可扣減的批次')),
      '尚無批次',
    );
  });

  test('InvalidQuantityException → 「批次剩餘數量不足」（m2 分流）', () {
    expect(
      itemActionErrorMessage(
        const InvalidQuantityException('批次現有數量 0.5 不足以扣減 1'),
      ),
      '批次剩餘數量不足',
    );
  });

  test('EntityNotFoundException → 「項目已不存在」', () {
    expect(
      itemActionErrorMessage(const EntityNotFoundException('Lot', 'l1')),
      '項目已不存在，可能已被刪除',
    );
  });

  test('EntityNotFoundException（Item）→ 「項目已不存在」', () {
    expect(
      itemActionErrorMessage(const EntityNotFoundException('Item', 'i1')),
      '項目已不存在，可能已被刪除',
    );
  });

  test('EntityNotFoundException（Node）→ 搬移目標位置分流訊息', () {
    expect(
      itemActionErrorMessage(const EntityNotFoundException('Node', 'n1')),
      '目標位置已不存在，可能已被刪除',
    );
  });

  test('EntityNotFoundException（Tag）→ 標籤分流訊息', () {
    expect(
      itemActionErrorMessage(const EntityNotFoundException('Tag', 't1')),
      '標籤已不存在，可能已被刪除',
    );
  });

  test('ArgumentError → 通用訊息（m7：不逐字暴露內部訊息）', () {
    expect(
      itemActionErrorMessage(
        ArgumentError.value(-1, 'minQuantity', '最低庫存不得為負數'),
      ),
      '操作失敗，請再試一次',
    );
  });

  test('未知例外 → 通用訊息', () {
    expect(itemActionErrorMessage(StateError('內部錯誤')), '操作失敗，請再試一次');
  });
}
