import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';

/// `DeletedBatchInfo` 的值語意（==／hashCode／toString）。
void main() {
  final DateTime deletedAt = DateTime.utc(2026, 1, 5, 12, 0);
  const List<String> names = <String>['置物櫃', '相簿'];

  DeletedBatchInfo build({
    String batchId = 'b1',
    DateTime? at,
    int nodes = 1,
    int items = 1,
    List<String> sampleNames = names,
  }) {
    return DeletedBatchInfo(
      batchId: batchId,
      deletedAt: at ?? deletedAt,
      nodeCount: nodes,
      itemCount: items,
      sampleNames: sampleNames,
    );
  }

  test('maxSampleNames 為 5', () {
    expect(DeletedBatchInfo.maxSampleNames, 5);
  });

  test('==：各欄位與 sampleNames 內容皆相同時相等（sampleNames 以內容比較）', () {
    final DeletedBatchInfo a = build();
    final DeletedBatchInfo copy = build(sampleNames: <String>[...names]);
    expect(copy.sampleNames, isNot(same(a.sampleNames)));
    expect(a, equals(copy));
    expect(a.hashCode, equals(copy.hashCode));
  });

  test('==：任一欄位不同或 sampleNames 長度／內容不同即不相等；非同型別不相等', () {
    final DeletedBatchInfo a = build();
    expect(a, isNot(equals(build(batchId: 'b2'))));
    expect(a, isNot(equals(build(at: DateTime.utc(2026, 1, 6, 12, 0)))));
    expect(a, isNot(equals(build(nodes: 2))));
    expect(a, isNot(equals(build(items: 2))));
    // 長度不同。
    expect(a, isNot(equals(build(sampleNames: <String>['置物櫃']))));
    // 長度相同、內容不同。
    expect(a, isNot(equals(build(sampleNames: <String>['置物櫃', '遙控器']))));
    expect(a, isNot(equals(Object())));
  });

  test('toString：含批次、時間、計數與名稱', () {
    expect(
      build().toString(),
      'DeletedBatchInfo(b1, 2026-01-05T12:00:00.000Z, nodes: 1, items: 1, '
      '[置物櫃, 相簿])',
    );
  });

  test('deletedAt 為 UTC instant（與資料庫 epoch 毫秒往返一致）', () {
    final DeletedBatchInfo info = DeletedBatchInfo(
      batchId: 'b1',
      deletedAt: DateTime.fromMillisecondsSinceEpoch(
        deletedAt.millisecondsSinceEpoch,
        isUtc: true,
      ),
      nodeCount: 0,
      itemCount: 0,
      sampleNames: const <String>[],
    );
    expect(info.deletedAt.isUtc, isTrue);
    expect(info.deletedAt, deletedAt);
  });
}
