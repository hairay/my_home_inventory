import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/fts/fts_sync.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

/// 所有節點的建立與搬移都使用同一個 FixedClock，時間戳可完全預測。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);
final int _nowMillis = _t1.millisecondsSinceEpoch;

/// TC-DB-01 / TC-DB-02 使用的樹狀結構：
/// 空間A → 箱子B → 內盒D → 最底層E（三層子孫），另有平行空間 房間C；
/// item i1 放在最底層E。
typedef _Tree = ({
  Node spaceA,
  Node roomC,
  Node boxB,
  Node innerD,
  Node bottomE,
});

Future<_Tree> _buildTree(AppDatabase db, DriftNodeRepository repo) async {
  final spaceA = await repo.createSpace('空間A', TemplateType.custom);
  final roomC = await repo.createSpace('房間C', TemplateType.custom);
  final boxB = await repo.createContainer(
    spaceA.id,
    '箱子B',
    TemplateType.movingBox,
  );
  final innerD = await repo.createContainer(
    boxB.id,
    '內盒D',
    TemplateType.movingBox,
  );
  final bottomE = await repo.createContainer(
    innerD.id,
    '最底層E',
    TemplateType.movingBox,
  );
  await db.customStatement(
    'INSERT INTO items (id, node_id, name, updated_at) VALUES (?, ?, ?, 1000)',
    ['i1', bottomE.id, '冬季毛衣'],
  );
  await rebuildItemsFts(db);
  return (
    spaceA: spaceA,
    roomC: roomC,
    boxB: boxB,
    innerD: innerD,
    bottomE: bottomE,
  );
}

Future<List<Map<String, dynamic>>> _nodesSnapshot(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT id, parent_id, name, node_type, template_type, material_path, '
        'sort_order, updated_at, deleted_at, delete_batch_id '
        'FROM nodes ORDER BY id',
      )
      .get();
  return rows.map((row) => Map<String, dynamic>.from(row.data)).toList();
}

Future<List<Map<String, dynamic>>> _ftsSnapshot(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT item_id, name, notes, tag_names, location_path '
        'FROM items_fts ORDER BY item_id',
      )
      .get();
  return rows.map((row) => Map<String, dynamic>.from(row.data)).toList();
}

/// 執行 moveNode 並斷言結果符合 [matcher]，且 nodes 全表與 items_fts 快照
/// 完全沒有變動（matcher 可為 throwsA(...) 或 no-op 的 completes）。
Future<void> _expectMoveKeepsSnapshot(
  AppDatabase db,
  DriftNodeRepository repo,
  String nodeId,
  String? newParentId,
  Matcher matcher,
) async {
  final nodesBefore = await _nodesSnapshot(db);
  final ftsBefore = await _ftsSnapshot(db);

  await expectLater(repo.moveNode(nodeId, newParentId), matcher);

  expect(await _nodesSnapshot(db), nodesBefore);
  expect(await _ftsSnapshot(db), ftsBefore);
}

Matcher get _invalidMove => throwsA(isA<InvalidMoveException>());
Matcher get _notFound => throwsA(isA<EntityNotFoundException>());

void main() {
  group('TC-DB-01：moveNode 搬移含三層子孫的容器', () {
    test('moveNode(B → C) 後子孫 material_path、FTS 麵包屑與 updated_at 全部正確更新', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      // 讓空間A的 updated_at 與搬移時間不同，驗證搬移不會觸碰它。
      await db.customStatement(
        'UPDATE nodes SET updated_at = 999 WHERE id = ?',
        [tree.spaceA.id],
      );

      await repo.moveNode(tree.boxB.id, tree.roomC.id);

      final boxB = (await repo.getNode(tree.boxB.id))!;
      final innerD = (await repo.getNode(tree.innerD.id))!;
      final bottomE = (await repo.getNode(tree.bottomE.id))!;
      expect(boxB.parentId, tree.roomC.id);
      expect(boxB.materialPath, '/${tree.roomC.id}/${tree.boxB.id}/');
      expect(
        innerD.materialPath,
        '/${tree.roomC.id}/${tree.boxB.id}/${tree.innerD.id}/',
      );
      expect(
        bottomE.materialPath,
        '/${tree.roomC.id}/${tree.boxB.id}/${tree.innerD.id}/${tree.bottomE.id}/',
      );
      // 搬移到的子樹全部蓋上 FixedClock 時間。
      expect(boxB.updatedAt, _nowMillis);
      expect(innerD.updatedAt, _nowMillis);
      expect(bottomE.updatedAt, _nowMillis);

      // 平行空間 A 完全不受影響。
      final spaceA = (await repo.getNode(tree.spaceA.id))!;
      expect(spaceA.materialPath, '/${tree.spaceA.id}/');
      expect(spaceA.updatedAt, 999);

      // item 本體不動，但 FTS 的 location_path 已是新麵包屑。
      final item = await db
          .customSelect("SELECT node_id FROM items WHERE id = 'i1'")
          .getSingle();
      expect(item.read<String>('node_id'), tree.bottomE.id);
      final ftsRow = await db
          .customSelect(
            "SELECT location_path FROM items_fts WHERE item_id = 'i1'",
          )
          .getSingle();
      expect(ftsRow.read<String>('location_path'), '房間C / 箱子B / 內盒D / 最底層E');
    });
  });

  group('TC-DB-02：moveNode 非法搬移與邊界', () {
    test('容器移入自己 → InvalidMoveException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.boxB.id,
        tree.boxB.id,
        _invalidMove,
      );
    });

    test('容器移入子容器 → InvalidMoveException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.boxB.id,
        tree.innerD.id,
        _invalidMove,
      );
    });

    test('容器移入孫容器 → InvalidMoveException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.boxB.id,
        tree.bottomE.id,
        _invalidMove,
      );
    });

    test('SPACE 移入 SPACE → InvalidMoveException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.spaceA.id,
        tree.roomC.id,
        _invalidMove,
      );
    });

    test('SPACE 移入 CONTAINER → InvalidMoveException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.spaceA.id,
        tree.boxB.id,
        _invalidMove,
      );
    });

    test('SPACE 移入自己 → InvalidMoveException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.spaceA.id,
        tree.spaceA.id,
        _invalidMove,
      );
    });

    test('節點不存在 → EntityNotFoundException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(db, repo, 'ghost', null, _notFound);
    });

    test('新父節點不存在 → EntityNotFoundException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.boxB.id,
        'ghost',
        _notFound,
      );
    });

    test('新父節點已軟刪除 → EntityNotFoundException，且資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      final oldBox = await repo.createContainer(
        tree.roomC.id,
        '舊箱F',
        TemplateType.movingBox,
      );
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [oldBox.id],
      );
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.boxB.id,
        oldBox.id,
        _notFound,
      );
    });

    test('移至目前父節點為 no-op：不拋例外且 updated_at 與快照完全不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      // 內盒D目前就在箱子B之下。
      await _expectMoveKeepsSnapshot(
        db,
        repo,
        tree.innerD.id,
        tree.boxB.id,
        completes,
      );
    });

    test('容器移至根層（newParentId = null）成功，子孫路徑與 FTS 麵包屑正確更新', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);

      await repo.moveNode(tree.boxB.id, null);

      final boxB = (await repo.getNode(tree.boxB.id))!;
      final innerD = (await repo.getNode(tree.innerD.id))!;
      final bottomE = (await repo.getNode(tree.bottomE.id))!;
      expect(boxB.parentId, isNull);
      expect(boxB.materialPath, '/${tree.boxB.id}/');
      expect(innerD.materialPath, '/${tree.boxB.id}/${tree.innerD.id}/');
      expect(
        bottomE.materialPath,
        '/${tree.boxB.id}/${tree.innerD.id}/${tree.bottomE.id}/',
      );
      expect(boxB.updatedAt, _nowMillis);
      expect(innerD.updatedAt, _nowMillis);
      expect(bottomE.updatedAt, _nowMillis);

      final spaceA = (await repo.getNode(tree.spaceA.id))!;
      expect(spaceA.materialPath, '/${tree.spaceA.id}/');

      final ftsRow = await db
          .customSelect(
            "SELECT location_path FROM items_fts WHERE item_id = 'i1'",
          )
          .getSingle();
      expect(ftsRow.read<String>('location_path'), '箱子B / 內盒D / 最底層E');
    });
  });

  group('renameNode', () {
    test(
      '改名後子樹內 item 的 items_fts.location_path 立即更新（TC-FTS-01 Repository 保證）',
      () async {
        final db = createTestDatabase();
        final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
        final tree = await _buildTree(db, repo);

        await repo.renameNode(tree.bottomE.id, '秘密夾層');

        final bottomE = (await repo.getNode(tree.bottomE.id))!;
        expect(bottomE.name, '秘密夾層');
        expect(bottomE.updatedAt, _nowMillis);
        final ftsRow = await db
            .customSelect(
              "SELECT location_path FROM items_fts WHERE item_id = 'i1'",
            )
            .getSingle();
        expect(ftsRow.read<String>('location_path'), '空間A / 箱子B / 內盒D / 秘密夾層');
      },
    );

    test('空名稱與純空白拋出 ArgumentError，資料庫快照不變', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final tree = await _buildTree(db, repo);
      final nodesBefore = await _nodesSnapshot(db);
      final ftsBefore = await _ftsSnapshot(db);

      await expectLater(repo.renameNode(tree.boxB.id, ''), throwsArgumentError);
      await expectLater(
        repo.renameNode(tree.boxB.id, '   '),
        throwsArgumentError,
      );

      expect(await _nodesSnapshot(db), nodesBefore);
      expect(await _ftsSnapshot(db), ftsBefore);
    });

    test('節點不存在拋出 EntityNotFoundException', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      await expectLater(repo.renameNode('ghost', '新名稱'), _notFound);
    });
  });

  group('createSpace / createContainer / getNode / listActiveChildren', () {
    test('createSpace 建立 parent NULL、material_path /<id>/ 的作用中空間', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));

      final space = await repo.createSpace('廚房', TemplateType.fridge);

      expect(space.parentId, isNull);
      expect(space.materialPath, '/${space.id}/');
      expect(space.nodeType, 'SPACE');
      expect(space.templateType, 'FRIDGE');
      expect(space.sortOrder, 0);
      expect(space.updatedAt, _nowMillis);
      expect(space.deletedAt, isNull);
    });

    test('createContainer 的 material_path 為父路徑串接自身 id，並尊重 sortOrder', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final space = await repo.createSpace('廚房', TemplateType.custom);

      final box = await repo.createContainer(
        space.id,
        '保鮮盒',
        TemplateType.movingBox,
        sortOrder: 5,
      );

      expect(box.parentId, space.id);
      expect(box.materialPath, '/${space.id}/${box.id}/');
      expect(box.nodeType, 'CONTAINER');
      expect(box.templateType, 'MOVING_BOX');
      expect(box.sortOrder, 5);
      expect(box.updatedAt, _nowMillis);
    });

    test('createContainer 父節點不存在拋出 EntityNotFoundException', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      await expectLater(
        repo.createContainer('ghost', '保鮮盒', TemplateType.movingBox),
        _notFound,
      );
    });

    test('createContainer 父節點已軟刪除拋出 EntityNotFoundException', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final space = await repo.createSpace('廚房', TemplateType.custom);
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [space.id],
      );

      await expectLater(
        repo.createContainer(space.id, '保鮮盒', TemplateType.movingBox),
        _notFound,
      );
    });

    test('getNode 對不存在與已軟刪除節點回傳 null', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final space = await repo.createSpace('廚房', TemplateType.custom);

      expect(await repo.getNode('ghost'), isNull);
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [space.id],
      );
      expect(await repo.getNode(space.id), isNull);
    });

    test('listActiveChildren 只回傳作用中子節點，已軟刪除者與其他節點不出現', () async {
      final db = createTestDatabase();
      final repo = DriftNodeRepository(db, clock: FixedClock(_t1));
      final kitchen = await repo.createSpace('廚房', TemplateType.custom);
      final garage = await repo.createSpace('車庫', TemplateType.custom);
      final box1 = await repo.createContainer(
        kitchen.id,
        '保鮮盒',
        TemplateType.movingBox,
      );
      final box2 = await repo.createContainer(
        kitchen.id,
        '乾貨箱',
        TemplateType.pantry,
      );
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [box2.id],
      );

      final children = await repo.listActiveChildren(kitchen.id);
      expect(children.map((node) => node.id), [box1.id]);

      final roots = await repo.listActiveChildren(null);
      expect(
        roots.map((node) => node.id),
        unorderedEquals([kitchen.id, garage.id]),
      );

      // 軟刪除的空間也不出現在根層列表。
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [kitchen.id],
      );
      final rootsAfter = await repo.listActiveChildren(null);
      expect(rootsAfter.map((node) => node.id), [garage.id]);
    });
  });
}
