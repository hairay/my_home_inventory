import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/search/domain/item_filter.dart';

void main() {
  group('ItemFilter 預設值', () {
    test('預設為無作用條件（any／非低庫存／無標籤／無位置）', () {
      const ItemFilter filter = ItemFilter();
      expect(filter.expiry, ExpiryFilter.any);
      expect(filter.lowStockOnly, isFalse);
      expect(filter.tagIds, isEmpty);
      expect(filter.locationNodeId, isNull);
      expect(filter.isActive, isFalse);
      expect(filter.activeConditionCount, 0);
    });
  });

  group('copyWith', () {
    test('保留未指定欄位、覆寫指定欄位', () {
      const ItemFilter base = ItemFilter(
        expiry: ExpiryFilter.expired,
        lowStockOnly: true,
        tagIds: <String>{'t1'},
        locationNodeId: 'node-1',
      );

      final ItemFilter onlyExpiry = base.copyWith(expiry: ExpiryFilter.any);
      expect(onlyExpiry.expiry, ExpiryFilter.any);
      expect(onlyExpiry.lowStockOnly, isTrue);
      expect(onlyExpiry.tagIds, <String>{'t1'});
      expect(onlyExpiry.locationNodeId, 'node-1');

      final ItemFilter onlyTags = base.copyWith(tagIds: <String>{'t2', 't3'});
      expect(onlyTags.expiry, ExpiryFilter.expired);
      expect(onlyTags.lowStockOnly, isTrue);
      expect(onlyTags.tagIds, <String>{'t2', 't3'});
      expect(onlyTags.locationNodeId, 'node-1');

      final ItemFilter onlyLowStock = base.copyWith(lowStockOnly: false);
      expect(onlyLowStock.lowStockOnly, isFalse);
      expect(onlyLowStock.expiry, ExpiryFilter.expired);
      expect(onlyLowStock.tagIds, <String>{'t1'});
    });

    test('copyWith(locationNodeId: null) 明確清除位置（區分「未指定」）', () {
      const ItemFilter base = ItemFilter(locationNodeId: 'node-1');

      final ItemFilter cleared = base.copyWith(locationNodeId: null);
      expect(cleared.locationNodeId, isNull);

      // 未傳入時保持原值。
      final ItemFilter untouched = base.copyWith(expiry: ExpiryFilter.any);
      expect(untouched.locationNodeId, 'node-1');
    });

    test('copyWith 產生新實例，原值不變', () {
      const ItemFilter base = ItemFilter(tagIds: <String>{'t1'});
      final ItemFilter next = base.copyWith(tagIds: <String>{'t1', 't2'});
      expect(base.tagIds, <String>{'t1'});
      expect(next.tagIds, <String>{'t1', 't2'});
    });
  });

  group('== 與 hashCode', () {
    test('內容相同即相等；tagIds 以集合相等比較（順序無關）', () {
      const ItemFilter a = ItemFilter(
        expiry: ExpiryFilter.expiringSoon,
        lowStockOnly: true,
        tagIds: <String>{'t1', 't2'},
        locationNodeId: 'node-1',
      );
      const ItemFilter b = ItemFilter(
        expiry: ExpiryFilter.expiringSoon,
        lowStockOnly: true,
        tagIds: <String>{'t2', 't1'},
        locationNodeId: 'node-1',
      );

      expect(a == b, isTrue);
      expect(a.hashCode, b.hashCode);
      expect(identical(a, b), isFalse);
    });

    test('任一欄位不同即不相等', () {
      const ItemFilter base = ItemFilter(
        expiry: ExpiryFilter.expired,
        lowStockOnly: true,
        tagIds: <String>{'t1'},
        locationNodeId: 'node-1',
      );

      expect(base == base.copyWith(expiry: ExpiryFilter.any), isFalse);
      expect(base == base.copyWith(lowStockOnly: false), isFalse);
      expect(base == base.copyWith(tagIds: <String>{'t2'}), isFalse);
      expect(base == base.copyWith(tagIds: <String>{'t1', 't2'}), isFalse);
      expect(base == base.copyWith(locationNodeId: 'node-2'), isFalse);
      expect(base == base.copyWith(locationNodeId: null), isFalse);
      expect(
        base.hashCode == base.copyWith(expiry: ExpiryFilter.any).hashCode,
        isNot(isTrue),
      );
    });

    test('與其他型別或非 ItemFilter 比較回傳 false', () {
      const ItemFilter base = ItemFilter();
      const Object notAFilter = 'not a filter';
      expect(base == notAFilter, isFalse);
      const Object anObject = Object();
      expect(base == anObject, isFalse);
    });
  });

  group('isActive / activeConditionCount', () {
    test('單一條件 → isActive true、count 1', () {
      expect(const ItemFilter(expiry: ExpiryFilter.expired).isActive, isTrue);
      expect(
        const ItemFilter(expiry: ExpiryFilter.expired).activeConditionCount,
        1,
      );
      expect(
        const ItemFilter(expiry: ExpiryFilter.expiringSoon)
            .activeConditionCount,
        1,
      );
      expect(const ItemFilter(lowStockOnly: true).activeConditionCount, 1);
      expect(
        const ItemFilter(locationNodeId: 'node-1').activeConditionCount,
        1,
      );
      expect(const ItemFilter(tagIds: <String>{'t1'}).activeConditionCount, 1);
    });

    test('多個條件 → count 為作用中條件數（標籤集合算 1）', () {
      const ItemFilter two = ItemFilter(
        lowStockOnly: true,
        locationNodeId: 'node-1',
      );
      expect(two.isActive, isTrue);
      expect(two.activeConditionCount, 2);

      // 多個標籤 id 仍算 1 個條件。
      const ItemFilter withManyTags = ItemFilter(
        expiry: ExpiryFilter.expiringSoon,
        tagIds: <String>{'t1', 't2', 't3'},
      );
      expect(withManyTags.isActive, isTrue);
      expect(withManyTags.activeConditionCount, 2);

      const ItemFilter all = ItemFilter(
        expiry: ExpiryFilter.expired,
        lowStockOnly: true,
        tagIds: <String>{'t1'},
        locationNodeId: 'node-1',
      );
      expect(all.activeConditionCount, 4);
    });

    test('空標籤集合與 any 到期狀態不算條件', () {
      const ItemFilter filter = ItemFilter(
        expiry: ExpiryFilter.any,
        tagIds: <String>{},
      );
      expect(filter.isActive, isFalse);
      expect(filter.activeConditionCount, 0);
    });
  });
}
