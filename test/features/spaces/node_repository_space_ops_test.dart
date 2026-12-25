import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// 所有寫入都使用同一個 FixedClock，時間戳可完全預測。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

/// 測試樹：空間A → 箱子B → 內盒D → 最底層E，另有平行空間 房間C。
typedef _Tree = ({
  Node spaceA,
  Node spaceC,
  Node boxB,
  Node innerD,
  Node bottomE,
});

Future<_Tree> _buildTree(AppDatabase db, DriftNodeRepository repo) async {
  final Node spaceA = await repo.createSpace('空間A', TemplateType.custom);
  final Node spaceC = await repo.createSpace('房間C', TemplateType.custom);
  final Node boxB = await repo.createContainer(
    spaceA.id,
    '箱子B',
    TemplateType.movingBox,
  );
  final Node innerD = await repo.createContainer(
    boxB.id,
    '內盒D',
    TemplateType.movingBox,
  );
  final Node bottomE = await repo.createContainer(
    innerD.id,
    '最底層E',
    TemplateType.movingBox,
  );
  return (
    spaceA: spaceA,
    spaceC: spaceC,
    boxB: boxB,
    innerD: innerD,
    bottomE: bottomE,
  );
}

/// 全域快照（nodes + items + inventory_logs + items_fts），供「例外後
/// 資料庫不變」斷言使用。
Future<List<Map<String, dynamic>>> _snapshot(AppDatabase db) async {
  final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
  for (final String table in <String>[
    'nodes',
    'items',
    'inventory_logs',
    'items_fts',
  ]) {
    final List<QueryRow> tableRows = await db
        .customSelect('SELECT * FROM $table ORDER BY 1')
        .get();
    rows.addAll(
      tableRows.map((QueryRow row) => Map<String, dynamic>.from(row.data)),
    );
  }
  return rows;
}

void main() {
  group('watchSubtreeItemCount', () {
    test('跨三層巢狀計數正確（各層子樹分別計數）', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final DriftItemRepository items = DriftItemRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await items.createItem(nodeId: tree.boxB.id, name: '衣物');
      await items.createItem(nodeId: tree.bottomE.id, name: '冬季毛衣');
      await items.createItem(nodeId: tree.spaceC.id, name: '其他空間物品');

      expect(await repo.watchSubtreeItemCount(tree.spaceA.id).first, 2);
      expect(await repo.watchSubtreeItemCount(tree.bottomE.id).first, 1);
      expect(await repo.watchSubtreeItemCount(tree.spaceC.id).first, 1);
    });

    test('建立物品、軟刪除物品、moveItemsAway 後發出新值', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final DriftItemRepository items = DriftItemRepository(
        db,
        clock: FixedClock(_t1),
      );
      final DriftTrashRepository trashRepo = DriftTrashRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);

      final StreamWatcher<int> watcher = StreamWatcher<int>(
        repo.watchSubtreeItemCount(tree.spaceA.id),
      );
      addTearDown(watcher.dispose);

      // 初始：無物品。
      expect(await watcher.next(), 0);

      // 建立物品 → +1（巢狀最底層也算）。
      final Future<int> first = watcher.next();
      await items.createItem(nodeId: tree.bottomE.id, name: '冬季毛衣');
      expect(await first, 1);

      final Future<int> second = watcher.next();
      await items.createItem(nodeId: tree.boxB.id, name: '衣物');
      expect(await second, 2);

      // 軟刪除一件 → 計數回到 1。
      final Item moved = await items.createItem(
        nodeId: tree.innerD.id,
        name: '備用電池',
      );
      final Future<int> third = watcher.next();
      expect(await third, 3);
      final Future<int> fourth = watcher.next();
      await trashRepo.softDeleteItem(moved.id);
      expect(await fourth, 2);

      // 物品搬出子樹 → 計數歸零（此時剩餘兩件全數搬至房間C）。
      final Future<int> fifth = watcher.next();
      final int movedCount = await repo.moveItemsAway(
        fromNodeId: tree.spaceA.id,
        toNodeId: tree.spaceC.id,
      );
      expect(movedCount, 2);
      expect(await fifth, 0);
    });
  });

  group('listMoveTargets', () {
    test('排除自己與其子孫；包含其他空間與上層節點', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);

      final List<Node> targets = await repo.listMoveTargets(tree.boxB.id);
      final List<String> ids = targets.map((Node n) => n.id).toList();

      expect(ids, isNot(contains(tree.boxB.id)), reason: '排除自己');
      expect(ids, isNot(contains(tree.innerD.id)), reason: '排除子容器');
      expect(ids, isNot(contains(tree.bottomE.id)), reason: '排除孫容器');
      expect(ids, containsAll(<String>[tree.spaceA.id, tree.spaceC.id]));
    });

    test('已軟刪除的空間與容器不列入', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      final Node boxF = await repo.createContainer(
        tree.spaceA.id,
        '舊箱F',
        TemplateType.movingBox,
      );
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id IN (?, ?)',
        [tree.spaceC.id, boxF.id],
      );

      final List<String> ids = (await repo.listMoveTargets(tree.boxB.id))
          .map((Node n) => n.id)
          .toList();
      expect(ids, isNot(contains(tree.spaceC.id)));
      expect(ids, isNot(contains(boxF.id)));
      expect(ids, contains(tree.spaceA.id));
    });

    test('排序：依所屬空間 sort_order、空間名，再依 material_path', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      final Node boxF = await repo.createContainer(
        tree.spaceA.id,
        '舊箱F',
        TemplateType.movingBox,
      );
      // 控制排序：房間C（sort 0）排在 空間A（sort 1）之前。
      await db.customStatement('UPDATE nodes SET sort_order = 1 WHERE id = ?', [
        tree.spaceA.id,
      ]);
      await db.customStatement('UPDATE nodes SET sort_order = 0 WHERE id = ?', [
        tree.spaceC.id,
      ]);

      final List<String> ids = (await repo.listMoveTargets(tree.boxB.id))
          .map((Node n) => n.id)
          .toList();
      // 房間C 的子樹節點在前，之後依路徑：空間A 自己（/A/）→ 舊箱F（/A/F/）。
      expect(ids, <String>[tree.spaceC.id, tree.spaceA.id, boxF.id]);
    });

    test('節點不存在 → EntityNotFoundException', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      await expectLater(
        repo.listMoveTargets('ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test('節點已軟刪除 → EntityNotFoundException', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [tree.boxB.id],
      );
      await expectLater(
        repo.listMoveTargets(tree.boxB.id),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test('空字串 id＝不排除任何子樹：全部作用中節點皆為候選，排序契約不變', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      // 控制排序：房間C（sort 0）排在 空間A（sort 1）之前。
      await db.customStatement('UPDATE nodes SET sort_order = 0 WHERE id = ?', [
        tree.spaceC.id,
      ]);
      await db.customStatement('UPDATE nodes SET sort_order = 1 WHERE id = ?', [
        tree.spaceA.id,
      ]);

      final List<String> ids = (await repo.listMoveTargets(''))
          .map((Node n) => n.id)
          .toList();

      // 空間與各層容器全部在候選內（不排除任何子樹——物品搬移情境）。
      expect(
        ids,
        unorderedEquals(<String>[
          tree.spaceA.id,
          tree.spaceC.id,
          tree.boxB.id,
          tree.innerD.id,
          tree.bottomE.id,
        ]),
      );
      // 排序契約與非空 id 相同：所屬空間 sort_order → 空間名 → material_path
      // （房間C 子樹在前；空間A 子樹依路徑 /A/ → /A/B/ → /A/B/D/ → /A/B/D/E/）。
      expect(ids, <String>[
        tree.spaceC.id,
        tree.spaceA.id,
        tree.boxB.id,
        tree.innerD.id,
        tree.bottomE.id,
      ]);
    });

    test('空字串 id 同樣不列入已軟刪除節點', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id IN (?, ?)',
        [tree.spaceC.id, tree.bottomE.id],
      );

      final List<String> ids = (await repo.listMoveTargets(''))
          .map((Node n) => n.id)
          .toList();
      expect(ids, isNot(contains(tree.spaceC.id)));
      expect(ids, isNot(contains(tree.bottomE.id)));
      expect(
        ids,
        unorderedEquals(<String>[tree.spaceA.id, tree.boxB.id, tree.innerD.id]),
      );
    });

    test('空字串 id 不做存在性檢查：無任何節點時回傳空清單而非例外', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      // 資料庫完全沒有節點：非空 id 會拋 EntityNotFoundException，空字串
      // 契約則直接回傳空清單（不拋例外）。
      expect(await repo.listMoveTargets(''), isEmpty);
      await expectLater(
        repo.listMoveTargets('ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );
    });
  });

  group('getBreadcrumb', () {
    test('回傳根到目標節點的麵包屑', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);

      expect(
        await repo.getBreadcrumb(tree.bottomE.id),
        '空間A / 箱子B / 內盒D / 最底層E',
      );
      expect(await repo.getBreadcrumb(tree.spaceA.id), '空間A');
    });

    test('節點已刪除回傳空字串', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [tree.bottomE.id],
      );
      expect(await repo.getBreadcrumb(tree.bottomE.id), '');
    });
  });

  group('moveItemsAway', () {
    test('巢狀內所有作用中物品移至目標；MOVE log 與 FTS location_path 正確', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final DriftItemRepository items = DriftItemRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      final Item i1 = await items.createItem(nodeId: tree.boxB.id, name: '衣物');
      final Item i2 = await items.createItem(
        nodeId: tree.innerD.id,
        name: '襪子',
      );
      final Item i3 = await items.createItem(
        nodeId: tree.bottomE.id,
        name: '冬季毛衣',
      );

      final int moved = await repo.moveItemsAway(
        fromNodeId: tree.spaceA.id,
        toNodeId: tree.spaceC.id,
      );
      expect(moved, 3);

      // 三件物品全數搬到 房間C（扁平化到目標節點）。
      for (final Item item in <Item>[i1, i2, i3]) {
        final Item? fetched = await items.getItem(item.id);
        expect(fetched, isNotNull);
        expect(fetched!.nodeId, tree.spaceC.id);
      }

      // 每筆 MOVE log：from_node_id 為原節點、to_node_id 為目標。
      final List<Map<String, dynamic>> logs =
          (await db
                  .customSelect(
                    "SELECT item_id, action_type, from_node_id, to_node_id "
                    "FROM inventory_logs WHERE action_type = 'MOVE' "
                    'ORDER BY item_id',
                  )
                  .get())
              .map((QueryRow row) => Map<String, dynamic>.from(row.data))
              .toList();
      expect(logs, hasLength(3));
      expect(
        logs.map((Map<String, dynamic> log) => log['action_type']),
        everyElement('MOVE'),
      );
      final Map<String, Map<String, dynamic>> logsByItem =
          <String, Map<String, dynamic>>{
            for (final Map<String, dynamic> log in logs)
              log['item_id'] as String: log,
          };
      expect(logsByItem[i1.id]!['from_node_id'], tree.boxB.id);
      expect(logsByItem[i2.id]!['from_node_id'], tree.innerD.id);
      expect(logsByItem[i3.id]!['from_node_id'], tree.bottomE.id);
      expect(
        logs.map((Map<String, dynamic> log) => log['to_node_id']),
        everyElement(tree.spaceC.id),
      );

      // FTS location_path 更新為目標麵包屑。
      for (final Item item in <Item>[i1, i2, i3]) {
        final QueryRow ftsRow = await db
            .customSelect(
              'SELECT location_path FROM items_fts WHERE item_id = ?',
              variables: [Variable.withString(item.id)],
            )
            .getSingle();
        expect(ftsRow.read<String>('location_path'), '房間C');
      }
    });

    test('目標位於來源子樹內 → InvalidMoveException 且資料庫不變', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final DriftItemRepository items = DriftItemRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await items.createItem(nodeId: tree.bottomE.id, name: '冬季毛衣');
      final List<Map<String, dynamic>> before = await _snapshot(db);

      // 目標為孫節點 bottomE。
      await expectLater(
        repo.moveItemsAway(
          fromNodeId: tree.spaceA.id,
          toNodeId: tree.bottomE.id,
        ),
        throwsA(
          isA<InvalidMoveException>().having(
            (InvalidMoveException e) => e.message,
            'message',
            contains('不可搬入即將刪除的容器'),
          ),
        ),
      );
      expect(await _snapshot(db), before);

      // 目標等於來源本身（同一節點）同樣拒絕。
      await expectLater(
        repo.moveItemsAway(
          fromNodeId: tree.spaceA.id,
          toNodeId: tree.spaceA.id,
        ),
        throwsA(isA<InvalidMoveException>()),
      );
      expect(await _snapshot(db), before);
    });

    test('目標不存在或已軟刪除 → EntityNotFoundException', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final DriftItemRepository items = DriftItemRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await items.createItem(nodeId: tree.bottomE.id, name: '冬季毛衣');
      final List<Map<String, dynamic>> before = await _snapshot(db);

      await expectLater(
        repo.moveItemsAway(fromNodeId: tree.spaceA.id, toNodeId: 'ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );
      expect(await _snapshot(db), before);

      // 軟刪除目標後重新建立基準快照（軟刪除本身的寫入是預期的）。
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [tree.spaceC.id],
      );
      final List<Map<String, dynamic>> afterSoftDelete = await _snapshot(db);
      await expectLater(
        repo.moveItemsAway(
          fromNodeId: tree.spaceA.id,
          toNodeId: tree.spaceC.id,
        ),
        throwsA(isA<EntityNotFoundException>()),
      );
      expect(await _snapshot(db), afterSoftDelete);
    });

    test('來源已軟刪除 → EntityNotFoundException', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);
      await db.customStatement(
        'UPDATE nodes SET deleted_at = 12345 WHERE id = ?',
        [tree.spaceA.id],
      );
      await expectLater(
        repo.moveItemsAway(
          fromNodeId: tree.spaceA.id,
          toNodeId: tree.spaceC.id,
        ),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test('來源無物品 → 回 0，不寫 MOVE log', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final _Tree tree = await _buildTree(db, repo);

      final int moved = await repo.moveItemsAway(
        fromNodeId: tree.spaceA.id,
        toNodeId: tree.spaceC.id,
      );
      expect(moved, 0);
      final QueryRow logs = await db
          .customSelect('SELECT COUNT(*) AS cnt FROM inventory_logs')
          .getSingle();
      expect(logs.read<int>('cnt'), 0);
    });
  });

  group('createSpace / createContainer 的 icon_name 與 color_hex', () {
    test('createSpace 傳入 iconName 與 colorHex 時寫入對應欄位', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );

      final Node space = await repo.createSpace(
        '冰箱',
        TemplateType.fridge,
        iconName: 'FRIDGE',
        colorHex: '#42A5F5',
      );
      expect(space.iconName, 'FRIDGE');
      expect(space.colorHex, '#42A5F5');
    });

    test('createContainer 傳入 iconName 與 colorHex 時寫入對應欄位', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final Node space = await repo.createSpace('廚房', TemplateType.custom);

      final Node box = await repo.createContainer(
        space.id,
        '保鮮盒',
        TemplateType.movingBox,
        iconName: 'MOVING_BOX',
        colorHex: '#66BB6A',
      );
      expect(box.iconName, 'MOVING_BOX');
      expect(box.colorHex, '#66BB6A');
    });

    test('未傳入時兩欄皆為 null（向後相容）', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );

      final Node space = await repo.createSpace('客廳', TemplateType.custom);
      expect(space.iconName, isNull);
      expect(space.colorHex, isNull);

      final Node box = await repo.createContainer(
        space.id,
        '置物櫃',
        TemplateType.custom,
      );
      expect(box.iconName, isNull);
      expect(box.colorHex, isNull);
    });

    test('colorHex 非法（缺 #、非十六進位、空字串）→ ArgumentError 且不寫入', () async {
      final AppDatabase db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final Node space = await repo.createSpace('廚房', TemplateType.custom);

      await expectLater(
        repo.createSpace('冰箱', TemplateType.fridge, colorHex: '42A5F5'),
        throwsArgumentError,
      );
      await expectLater(
        repo.createSpace('冰箱', TemplateType.fridge, colorHex: '#GGGGGG'),
        throwsArgumentError,
      );
      await expectLater(
        repo.createContainer(
          space.id,
          '保鮮盒',
          TemplateType.movingBox,
          colorHex: '',
        ),
        throwsArgumentError,
      );

      // 驗證失敗未留下任何節點（createSpace 的拒絕發生於交易前，
      // createContainer 的父節點本身除外）。
      final QueryRow count = await db
          .customSelect('SELECT COUNT(*) AS cnt FROM nodes')
          .getSingle();
      expect(count.read<int>('cnt'), 1, reason: '僅既有空間，無新增節點');
    });
  });
}
