import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// watch 測試共用的固定時間。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

void main() {
  late AppDatabase db;
  late DriftItemRepository itemRepo;
  late DriftNodeRepository nodeRepo;
  late DriftTrashRepository trashRepo;

  setUp(() {
    db = createTestDatabase();
    itemRepo = DriftItemRepository(db, clock: FixedClock(_t1));
    nodeRepo = DriftNodeRepository(db, clock: FixedClock(_t1));
    trashRepo = DriftTrashRepository(db, clock: FixedClock(_t1));
  });

  group('watchItemsInNode', () {
    test('初始為空，新增與軟刪除後發出新值，依 name、id 排序', () async {
      final Node space = await nodeRepo.createSpace('客廳', TemplateType.custom);
      final watcher = StreamWatcher<List<Item>>(
        itemRepo.watchItemsInNode(space.id),
      );
      addTearDown(watcher.dispose);

      expect(await watcher.next(), isEmpty);

      final Future<List<Item>> firstItem = watcher.next();
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '護照');
      final List<Item> one = await firstItem;
      expect(one, hasLength(1));
      expect(one[0].name, equals('護照'));
      expect(one[0].id, equals(item.id));

      // 相同前綴下依 name 排序：護 (U+8B77) 在電 (U+96FB) 前。
      final Future<List<Item>> twoItems = watcher.next();
      final Item battery = await itemRepo.createItem(
        nodeId: space.id,
        name: '電池',
      );
      final List<Item> two = await twoItems;
      expect(
        two.map((Item i) => i.id),
        orderedEquals(<String>[item.id, battery.id]),
      );

      // 軟刪除護照後只發出電池。
      final Future<List<Item>> afterDelete = watcher.next();
      await trashRepo.softDeleteItem(item.id);
      final List<Item> remaining = await afterDelete;
      expect(remaining, hasLength(1));
      expect(remaining[0].id, equals(battery.id));
    });

    test('只發布目標節點的物品', () async {
      final Node livingRoom = await nodeRepo.createSpace(
        '客廳',
        TemplateType.custom,
      );
      final Node bedroom = await nodeRepo.createSpace(
        '臥室',
        TemplateType.custom,
      );
      final livingRoomWatcher = StreamWatcher<List<Item>>(
        itemRepo.watchItemsInNode(livingRoom.id),
      );
      final bedroomWatcher = StreamWatcher<List<Item>>(
        itemRepo.watchItemsInNode(bedroom.id),
      );
      addTearDown(livingRoomWatcher.dispose);
      addTearDown(bedroomWatcher.dispose);

      expect(await livingRoomWatcher.next(), isEmpty);
      expect(await bedroomWatcher.next(), isEmpty);

      final Future<List<Item>> livingRoomChange = livingRoomWatcher.next();
      final Future<List<Item>> bedroomChange = bedroomWatcher.next();
      await itemRepo.createItem(nodeId: livingRoom.id, name: '電視遙控器');

      final List<Item> livingRoomItems = await livingRoomChange;
      expect(livingRoomItems, hasLength(1));
      expect(livingRoomItems[0].name, equals('電視遙控器'));

      // 臥室的 stream 也發出新值，但內容仍為空。
      final List<Item> bedroomItems = await bedroomChange;
      expect(bedroomItems, isEmpty);
    });
  });

  group('watchItem', () {
    test('初始發出現值，改名與軟刪除後發出新值', () async {
      final Node space = await nodeRepo.createSpace('書房', TemplateType.custom);
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '字典');

      final watcher = StreamWatcher<Item?>(itemRepo.watchItem(item.id));
      addTearDown(watcher.dispose);

      // 初始：物品已存在。
      final Item? initial = await watcher.next();
      expect(initial, isNotNull);
      expect(initial!.name, equals('字典'));

      // 改名。
      final Future<Item?> renamed = watcher.next();
      await itemRepo.updateItem(item.id, name: '英漢字典');
      final Item? renamedItem = await renamed;
      expect(renamedItem, isNotNull);
      expect(renamedItem!.name, equals('英漢字典'));

      // 軟刪除 → null。
      final Future<Item?> deleted = watcher.next();
      await trashRepo.softDeleteItem(item.id);
      expect(await deleted, isNull);
    });
  });

  group('watchActiveLots', () {
    test('新增批次與調整數量後發出新值，排序與 activeLots 一致（FEFO）', () async {
      final Node space = await nodeRepo.createSpace('廚房', TemplateType.custom);
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');

      final watcher = StreamWatcher<List<ItemLot>>(
        itemRepo.watchActiveLots(item.id),
      );
      addTearDown(watcher.dispose);

      expect(await watcher.next(), isEmpty);

      // 新增兩筆批次（早到期的先進）。
      final Future<List<ItemLot>> firstLot = watcher.next();
      final ItemLot early = await itemRepo.addLot(
        item.id,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final List<ItemLot> one = await firstLot;
      expect(one, hasLength(1));
      expect(one[0].id, equals(early.id));

      final Future<List<ItemLot>> secondLot = watcher.next();
      final ItemLot lateLot = await itemRepo.addLot(
        item.id,
        expiryDate: DateTime.utc(2026, 12, 31),
      );
      final List<ItemLot> two = await secondLot;
      expect(
        two.map((ItemLot lot) => lot.id),
        orderedEquals(<String>[early.id, lateLot.id]),
      );

      // 調整數量後發出新值。
      final Future<List<ItemLot>> adjusted = watcher.next();
      await itemRepo.adjustLotQuantity(early.id, 5);
      final List<ItemLot> lots = await adjusted;
      expect(lots[0].id, equals(early.id));
      expect(lots[0].quantity, equals(5));
      expect(lots[1].quantity, equals(1));

      // 與 activeLots（Future 版）的排序一致（FEFO）。
      final List<ItemLot> activeOrder = await itemRepo.activeLots(item.id);
      expect(
        activeOrder.map((ItemLot lot) => lot.id),
        orderedEquals(<String>[early.id, lateLot.id]),
      );
    });
  });
}
