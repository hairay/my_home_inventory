import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/search/domain/search_hit.dart';

void main() {
  test('toString 含所有欄位值', () {
    const SearchHit hit = SearchHit(
      itemId: 'i1',
      name: '保溫瓶',
      nodeId: 'node-1',
      locationPath: '客廳 / 冰箱',
      totalQuantity: 2.5,
      earliestExpiry: null,
      remindDaysBefore: 7,
    );

    final String text = hit.toString();
    expect(text, contains('itemId: i1'));
    expect(text, contains('name: 保溫瓶'));
    expect(text, contains('nodeId: node-1'));
    expect(text, contains('locationPath: 客廳 / 冰箱'));
    expect(text, contains('totalQuantity: 2.5'));
    expect(text, contains('earliestExpiry: null'));
    expect(text, contains('remindDaysBefore: 7'));
  });

  test('toString 含非 null 的 earliestExpiry（ISO 表示）；預設值齊全', () {
    final SearchHit hit = SearchHit(
      itemId: 'i2',
      name: '鮮奶',
      nodeId: 'node-1',
      locationPath: '客廳',
      totalQuantity: 2,
      earliestExpiry: DateTime.utc(2026, 2, 1),
      remindDaysBefore: 3,
    );
    expect(hit.totalQuantity, 2);
    expect(hit.earliestExpiry, DateTime.utc(2026, 2, 1));
    expect(hit.remindDaysBefore, 3);
    expect(hit.toString(), contains('earliestExpiry: 2026-02-01'));
    expect(hit.toString(), contains('remindDaysBefore: 3'));

    // 預設值（總量 0、無到期日與自訂門檻）不拋例外。
    const SearchHit minimal = SearchHit(
      itemId: 'i3',
      name: '相簿',
      nodeId: 'node-1',
      locationPath: '客廳',
    );
    expect(minimal.totalQuantity, 0);
    expect(minimal.earliestExpiry, isNull);
    expect(minimal.remindDaysBefore, isNull);
    expect(minimal.toString(), startsWith('SearchHit(itemId: i3'));
  });
}
