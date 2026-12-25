import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

/// `NodeRepository.getAncestors`（容器內容頁麵包屑的資料來源）：
/// 根 → 葉順序（含自身）、節點不存在與祖先鏈斷裂的行為。
void main() {
  final DateTime t1 = DateTime.utc(2026, 1, 15, 8, 30);

  late AppDatabase db;
  late DriftNodeRepository nodeRepo;
  late DriftTrashRepository trashRepo;

  setUp(() {
    db = createTestDatabase();
    nodeRepo = DriftNodeRepository(db, clock: FixedClock(t1));
    trashRepo = DriftTrashRepository(db, clock: FixedClock(t1));
  });

  test('回傳根 → 葉的完整鏈（含自身）', () async {
    final Node space = await nodeRepo.createSpace('客廳', TemplateType.custom);
    final Node cabinet = await nodeRepo.createContainer(
      space.id,
      '收納櫃',
      TemplateType.custom,
    );
    final Node box = await nodeRepo.createContainer(
      cabinet.id,
      '紙箱',
      TemplateType.movingBox,
    );

    final List<Node> chain = await nodeRepo.getAncestors(box.id);
    expect(
      chain.map((Node n) => n.id),
      orderedEquals(<String>[space.id, cabinet.id, box.id]),
    );

    // 空間自身即為根：單一元素。
    final List<Node> rootChain = await nodeRepo.getAncestors(space.id);
    expect(rootChain, hasLength(1));
    expect(rootChain.single.id, space.id);

    // 中層節點亦然。
    final List<Node> midChain = await nodeRepo.getAncestors(cabinet.id);
    expect(
      midChain.map((Node n) => n.id),
      orderedEquals(<String>[space.id, cabinet.id]),
    );
  });

  test('祖先鏈中層被軟刪除（子孫仍作用中）→ 空清單（m6）', () async {
    final Node space = await nodeRepo.createSpace('客廳', TemplateType.custom);
    final Node cabinet = await nodeRepo.createContainer(
      space.id,
      '收納櫃',
      TemplateType.custom,
    );
    final Node box = await nodeRepo.createContainer(
      cabinet.id,
      '紙箱',
      TemplateType.custom,
    );

    // 只軟刪中層（子孫仍作用中，模擬不一致的歷史資料）→ 鏈中斷。
    await db.customUpdate(
      'UPDATE nodes SET deleted_at = ? WHERE id = ?',
      variables: [
        Variable.withInt(t1.millisecondsSinceEpoch),
        Variable.withString(cabinet.id),
      ],
      updates: {db.nodes},
    );
    expect(await nodeRepo.getAncestors(box.id), isEmpty);
    // 中層自身的鏈也缺失。
    expect(await nodeRepo.getAncestors(cabinet.id), isEmpty);
  });

  test('節點不存在 → 空清單（不拋例外）', () async {
    expect(await nodeRepo.getAncestors('no-such-id'), isEmpty);
  });

  test('節點已軟刪除 → 空清單', () async {
    final Node space = await nodeRepo.createSpace('客廳', TemplateType.custom);
    final Node box = await nodeRepo.createContainer(
      space.id,
      '紙箱',
      TemplateType.custom,
    );
    await trashRepo.softDeleteSubtree(box.id);

    expect(await nodeRepo.getAncestors(box.id), isEmpty);
  });
}
