import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/interfaces/digest_summary.dart';

/// `DigestSummary` 的值語意（==／hashCode／toString）。
///
/// 以區域變數建立實例，使建構子在執行期實際被呼叫（非常數折疊）。
DigestSummary build({int expired = 1, int expiring = 2, int lowStock = 3}) {
  return DigestSummary(
    expiredCount: expired,
    expiringCount: expiring,
    lowStockCount: lowStock,
  );
}

void main() {
  test('==：三個計數皆相同才相等；非同型別不相等', () {
    expect(build(), equals(build()));
    expect(build(), isNot(equals(build(expired: 0))));
    expect(build(), isNot(equals(build(expiring: 0))));
    expect(build(), isNot(equals(build(lowStock: 0))));
    expect(build(), isNot(equals(Object())));
  });

  test('hashCode：等值物件雜湊相同', () {
    expect(build().hashCode, equals(build().hashCode));
  });

  test('toString：含三類計數', () {
    expect(
      build().toString(),
      'DigestSummary(expired: 1, expiring: 2, lowStock: 3)',
    );
  });
}
