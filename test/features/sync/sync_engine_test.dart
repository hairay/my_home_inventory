import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/sync/domain/sync_engine.dart';

void main() {
  test('TC-SYNC-01: merges disjoint offline edits via field_versions_json', () {
    final result = mergeFieldVersions(
      localFields: <String, Object?>{'name': '鮮乳（改名）', 'notes': '舊備註'},
      localVersions: <String, int>{'name': 5, 'notes': 2},
      remoteFields: <String, Object?>{'name': '鮮乳', 'notes': '低溫保存'},
      remoteVersions: <String, int>{'name': 3, 'notes': 6},
    );

    expect(result.fields['name'], '鮮乳（改名）');
    expect(result.fieldVersions['name'], 5);
    expect(result.fields['notes'], '低溫保存');
    expect(result.fieldVersions['notes'], 6);
  });

  test(
    'TC-SYNC-02: concurrent LOT_QTY_DELTA clamps at 0 and op_id is idempotent',
    () {
      final processor = LotDeltaProcessor();

      // Start with quantity 1: two family members both subtract 1.
      var qty = 1.0;
      qty = processor.applyDelta(opId: 'op-a', currentQuantity: qty, delta: -1);
      expect(qty, 0.0);

      // Re-sending op-a must not apply again.
      qty = processor.applyDelta(opId: 'op-a', currentQuantity: 1.0, delta: -1);
      expect(qty, 1.0);
      expect(processor.hasProcessed('op-a'), isTrue);

      // Concurrent op-b when qty is already 0 clamps at 0 (never negative).
      qty = processor.applyDelta(opId: 'op-b', currentQuantity: 0.0, delta: -1);
      expect(qty, 0.0);
    },
  );
}
