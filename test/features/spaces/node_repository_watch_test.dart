import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// watch 測試共用的固定時間。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);
final int _nowMillis = _t1.millisecondsSinceEpoch;

void main() {
  late AppDatabase db;
  late DriftNodeRepository repo;
  late DriftTrashRepository trashRepo;

  setUp(() {
    db = createTestDatabase();
    repo = DriftNodeRepository(db, clock: FixedClock(_t1));
    trashRepo = DriftTrashRepository(db, clock: FixedClock(_t1));
  });

  group('watchSpaces', () {
    test('初始為空，建立空間後發出新值，軟刪除後再次發出空清單', () async {
      final watcher = StreamWatcher<List<Node>>(repo.watchSpaces());
      addTearDown(watcher.dispose);

      // 初始查詢：DB 為空。
      expect(await watcher.next(), isEmpty);

      final Future<List<Node>> created = watcher.next();
      final Node space = await repo.createSpace('客廳', TemplateType.custom);
      final List<Node> spaces = await created;
      expect(spaces, hasLength(1));
      expect(spaces[0].name, equals('客廳'));
      expect(spaces[0].id, equals(space.id));

      final Future<List<Node>> deleted = watcher.next();
      await trashRepo.softDeleteSubtree(space.id);
      expect(await deleted, isEmpty);
    });

    test('根層清單依 sort_order、name 排序，且不含容器', () async {
      await repo.createSpace('儲藏室', TemplateType.custom);
      final Node livingRoom = await repo.createSpace('客廳', TemplateType.custom);

      final watcher = StreamWatcher<List<Node>>(repo.watchSpaces());
      addTearDown(watcher.dispose);

      // 初始：兩個空間，相同 sort_order（0）時依名稱排序，
      // 「儲藏室」(U+5132) 在「客廳」(U+5BA2) 前。
      final List<Node> initial = await watcher.next();
      expect(initial, hasLength(2));
      expect(initial[0].name, equals('儲藏室'));
      expect(initial[1].name, equals('客廳'));

      // 建立容器不應出現在根層清單（但會發出新值）。
      final Future<List<Node>> afterContainer = watcher.next();
      await repo.createContainer(livingRoom.id, '置物櫃', TemplateType.custom);
      final List<Node> spaces = await afterContainer;
      expect(spaces, hasLength(2));
      expect(spaces.map((Node n) => n.name), isNot(contains('置物櫃')));
    });
  });

  group('watchActiveChildren', () {
    test('在資料變更後發出新值：新增與軟刪除', () async {
      final Node space = await repo.createSpace('臥室', TemplateType.custom);
      final watcher = StreamWatcher<List<Node>>(
        repo.watchActiveChildren(space.id),
      );
      addTearDown(watcher.dispose);

      expect(await watcher.next(), isEmpty);

      final Future<List<Node>> firstChild = watcher.next();
      final Node closet = await repo.createContainer(
        space.id,
        '衣櫃',
        TemplateType.closet,
      );
      final List<Node> oneChild = await firstChild;
      expect(oneChild, hasLength(1));
      expect(oneChild[0].name, equals('衣櫃'));

      // 相同 sort_order 時依名稱排序：書 (U+66F8) 在衣 (U+8863) 前。
      final Future<List<Node>> twoChildren = watcher.next();
      final Node desk = await repo.createContainer(
        space.id,
        '書桌',
        TemplateType.custom,
      );
      final List<Node> children = await twoChildren;
      expect(
        children.map((Node n) => n.name),
        orderedEquals(<String>['書桌', '衣櫃']),
      );

      // 軟刪除衣櫃後只發出書桌。
      final Future<List<Node>> afterDelete = watcher.next();
      await trashRepo.softDeleteSubtree(closet.id);
      final List<Node> remaining = await afterDelete;
      expect(remaining, hasLength(1));
      expect(remaining[0].id, equals(desk.id));
    });

    test('根層（null）與容器層各自獨立發布', () async {
      final Node kitchen = await repo.createSpace('廚房', TemplateType.custom);
      final rootWatcher = StreamWatcher<List<Node>>(
        repo.watchActiveChildren(null),
      );
      final childWatcher = StreamWatcher<List<Node>>(
        repo.watchActiveChildren(kitchen.id),
      );
      addTearDown(rootWatcher.dispose);
      addTearDown(childWatcher.dispose);

      // 初始狀態：根層有一個空間、容器層為空。
      final List<Node> initialRoot = await rootWatcher.next();
      expect(initialRoot, hasLength(1));
      expect(initialRoot[0].name, equals('廚房'));
      expect(await childWatcher.next(), isEmpty);

      // 新增容器：兩條 stream 都發出新值。
      final Future<List<Node>> nextRoot = rootWatcher.next();
      final Future<List<Node>> nextChild = childWatcher.next();
      await repo.createContainer(kitchen.id, '冷凍庫', TemplateType.fridge);

      final List<Node> root = await nextRoot;
      expect(root, hasLength(1));
      expect(root.map((Node n) => n.name), isNot(contains('冷凍庫')));

      final List<Node> children = await nextChild;
      expect(children, hasLength(1));
      expect(children[0].name, equals('冷凍庫'));
    });
  });

  group('watchNode', () {
    test('不存在 → 建立 → 改名 → 軟刪除，皆發出新值', () async {
      const String nodeId = '11111111-2222-3333-4444-555555555555';
      final watcher = StreamWatcher<Node?>(repo.watchNode(nodeId));
      addTearDown(watcher.dispose);

      // 初始：節點不存在 → null。
      expect(await watcher.next(), isNull);

      // 建立固定 id 的節點（typed insert，會通知 drift 的 stream 更新系統）。
      final Future<Node?> created = watcher.next();
      await db
          .into(db.nodes)
          .insert(
            NodesCompanion.insert(
              id: nodeId,
              name: '車庫',
              nodeType: NodeType.space.storageValue,
              templateType: TemplateType.custom.storageValue,
              materialPath: '/$nodeId/',
              updatedAt: _nowMillis,
            ),
          );
      final Node? inserted = await created;
      expect(inserted, isNotNull);
      expect(inserted!.name, equals('車庫'));

      // 改名。
      final Future<Node?> renamed = watcher.next();
      await repo.renameNode(nodeId, '機車庫');
      final Node? renamedNode = await renamed;
      expect(renamedNode, isNotNull);
      expect(renamedNode!.name, equals('機車庫'));

      // 軟刪除 → null。
      final Future<Node?> deleted = watcher.next();
      await trashRepo.softDeleteSubtree(nodeId);
      expect(await deleted, isNull);
    });
  });
}
