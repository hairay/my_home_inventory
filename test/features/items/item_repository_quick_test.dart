import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// 快速加減（FEFO）、物品彙整 watch、Undo 與 `adjustLotQuantity(note:)`
/// 的 repository 測試。
void main() {
  final DateTime t1 = DateTime.utc(2026, 1, 15, 8, 30);

  late AppDatabase db;
  late DriftItemRepository itemRepo;
  late DriftNodeRepository nodeRepo;
  late DriftTrashRepository trashRepo;

  setUp(() {
    db = createTestDatabase();
    itemRepo = DriftItemRepository(db, clock: FixedClock(t1));
    nodeRepo = DriftNodeRepository(db, clock: FixedClock(t1));
    trashRepo = DriftTrashRepository(db, clock: FixedClock(t1));
  });

  Future<Node> newSpace(String name) =>
      nodeRepo.createSpace(name, TemplateType.custom);

  /// 讀取某物品的全部稽核紀錄（依建立時間）。
  Future<List<InventoryLog>> logsFor(String itemId) {
    return (db.select(
      db.inventoryLogs,
    )..where((tbl) => tbl.itemId.equals(itemId))).get();
  }

  group('watchItemSummariesInNode', () {
    test('初始發出物品清單；軟刪除物品與批次後皆被排除（m6）', () async {
      final Node space = await newSpace('客廳');
      final Item milk = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final Item album = await itemRepo.createItem(
        nodeId: space.id,
        name: '相簿',
      );
      await itemRepo.addLot(milk.id, quantity: 2);
      final ItemLot albumLot = await itemRepo.addLot(album.id, quantity: 3);

      final watcher = StreamWatcher<List<ItemSummary>>(
        itemRepo.watchItemSummariesInNode(space.id),
      );
      addTearDown(watcher.dispose);

      final List<ItemSummary> initial = await watcher.next();
      expect(initial, hasLength(2));

      // 軟刪除「鮮奶」（物品與其批次整批標記）→ 只剩相簿。
      final Future<List<ItemSummary>> afterDelete = watcher.next();
      await trashRepo.softDeleteItem(milk.id);
      final List<ItemSummary> after = await afterDelete;
      expect(after, hasLength(1));
      expect(after.single.item.id, album.id);
      expect(after.single.totalQuantity, 3);

      // 只軟刪批次（物品仍作用中；模擬批次層級的歷史資料）→ 相簿總量歸 0。
      final Future<List<ItemSummary>> afterLotDelete = watcher.next();
      await db.customUpdate(
        'UPDATE item_lots SET deleted_at = ? WHERE id = ?',
        variables: [
          Variable.withInt(t1.millisecondsSinceEpoch),
          Variable.withString(albumLot.id),
        ],
        updates: {db.itemLots},
      );
      final List<ItemSummary> finalSummaries = await afterLotDelete;
      expect(finalSummaries, hasLength(1));
      expect(finalSummaries.single.item.id, album.id);
      expect(finalSummaries.single.totalQuantity, 0);
      expect(finalSummaries.single.earliestExpiry, isNull);
    });

    test('總量與最早到期聚合正確，0 庫存批次不參與最早到期', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      // L1：較早到期但已用完（qty 0）；L2：較晚到期有庫存。
      final ItemLot l1 = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 1, 1),
      );
      await itemRepo.adjustLotQuantity(l1.id, 0);
      final ItemLot l2 = await itemRepo.addLot(
        item.id,
        quantity: 3,
        expiryDate: DateTime.utc(2026, 12, 31),
      );

      final List<ItemSummary> summaries = await itemRepo
          .watchItemSummariesInNode(space.id)
          .first;
      expect(summaries, hasLength(1));
      expect(summaries.single.totalQuantity, 3); // 0 + 3
      expect(summaries.single.earliestExpiry, DateTime.utc(2026, 12, 31));
      expect(l2.id, isNot(l1.id));
    });

    test('壞到期日不擊垮整頁：該物品視為無到期日、其他正常、有上報（M4）', () async {
      final Node space = await newSpace('客廳');
      final Item milk = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final Item album = await itemRepo.createItem(
        nodeId: space.id,
        name: '相簿',
      );
      await itemRepo.addLot(
        milk.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final ItemLot albumLot = await itemRepo.addLot(
        album.id,
        quantity: 3,
        expiryDate: DateTime.utc(2026, 12, 31),
      );
      // 直接以 SQL 寫入壞到期日（模擬歷史／匯入的壞資料）。
      await db.customUpdate(
        'UPDATE item_lots SET expiry_date = ? WHERE id = ?',
        variables: [
          Variable.withString('not-a-date'),
          Variable.withString(albumLot.id),
        ],
        updates: {db.itemLots},
      );

      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      final List<ItemSummary> summaries = await itemRepo
          .watchItemSummariesInNode(space.id)
          .first;

      final Map<String, ItemSummary> byItem = <String, ItemSummary>{
        for (final ItemSummary s in summaries) s.item.id: s,
      };
      // 好資料不受影響。
      expect(byItem[milk.id]!.earliestExpiry, DateTime.utc(2026, 6, 1));
      // 壞值視為無到期日（不拋例外、stream 不進錯誤狀態）。
      expect(byItem[album.id]!.earliestExpiry, isNull);
      expect(byItem[album.id]!.totalQuantity, 3);
      // 有上報（非靜默）。
      expect(reported, hasLength(1));
      expect(reported.single.library, 'iso_date');
    });

    test('資料變動後發出新值（新增批次、扣減），依 name, id 排序', () async {
      final Node space = await newSpace('客廳');
      final Item milk = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final watcher = StreamWatcher<List<ItemSummary>>(
        itemRepo.watchItemSummariesInNode(space.id),
      );
      addTearDown(watcher.dispose);

      expect(await watcher.next(), hasLength(1));

      // 新增批次 → 發出總量 2。
      final Future<List<ItemSummary>> afterAdd = watcher.next();
      final ItemLot lot = await itemRepo.addLot(
        milk.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final List<ItemSummary> added = await afterAdd;
      expect(added.single.totalQuantity, 2);
      expect(added.single.earliestExpiry, DateTime.utc(2026, 6, 1));

      // 扣減 1 → 發出總量 1。
      final Future<List<ItemSummary>> afterAdjust = watcher.next();
      await itemRepo.adjustLotQuantity(lot.id, 1);
      final List<ItemSummary> adjusted = await afterAdjust;
      expect(adjusted.single.totalQuantity, 1);

      // 第二件物品（名稱在前）→ 排序 name 升冪。
      final Future<List<ItemSummary>> afterSecond = watcher.next();
      final Item egg = await itemRepo.createItem(nodeId: space.id, name: '雞蛋');
      final List<ItemSummary> two = await afterSecond;
      expect(two, hasLength(2));
      expect(two[0].item.id, egg.id); // 「雞蛋」(U+96DE) < 「鮮奶」(U+9BAE)
      expect(two[1].item.id, milk.id);
    });
  });

  group('consumeOneFefo', () {
    test('只扣最早到期批次並寫 CONSUME log，回傳異動供 Undo', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot early = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final ItemLot lateLot = await itemRepo.addLot(
        item.id,
        quantity: 3,
        expiryDate: DateTime.utc(2026, 12, 31),
      );

      final QuantityChange change = await itemRepo.consumeOneFefo(item.id);

      expect(change.lotId, early.id);
      expect(change.previousQuantity, 2);
      expect(change.newQuantity, 1);

      final List<ItemLot> lots = await itemRepo.activeLots(item.id);
      final Map<String, double> byId = <String, double>{
        for (final ItemLot lot in lots) lot.id: lot.quantity,
      };
      expect(byId[early.id], 1); // FEFO 目標扣 1
      expect(byId[lateLot.id], 3); // 其他批次不變

      final List<InventoryLog> logs = await logsFor(item.id);
      final InventoryLog consumeLog = logs.last;
      expect(consumeLog.actionType, 'CONSUME');
      expect(consumeLog.lotId, early.id);
      expect(consumeLog.quantityDelta, -1);
    });

    test('同到期日取 updated_at 最小者', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      // 兩筆批次以不同時鐘寫入，使 updated_at 可預期（同到期日）。
      final DriftItemRepository earlierRepo = DriftItemRepository(
        db,
        clock: FixedClock(t1),
      );
      final DriftItemRepository laterRepo = DriftItemRepository(
        db,
        clock: FixedClock(t1.add(const Duration(seconds: 30))),
      );
      final ItemLot first = await earlierRepo.addLot(
        item.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final ItemLot second = await laterRepo.addLot(
        item.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 6, 1),
      );

      final QuantityChange change = await itemRepo.consumeOneFefo(item.id);
      expect(change.lotId, first.id);
      expect(change.lotId, isNot(second.id));
    });

    test('無批次 → 拋 NoLotAvailableException，資料庫快照不變（m2）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '相簿');
      final List<ItemLot> beforeLots = await itemRepo.activeLots(item.id);
      final int beforeLogCount = (await logsFor(item.id)).length;

      await expectLater(
        itemRepo.consumeOneFefo(item.id),
        throwsA(
          isA<NoLotAvailableException>().having(
            (NoLotAvailableException e) => e.message,
            'message',
            '沒有可扣減的批次',
          ),
        ),
      );

      expect(await itemRepo.activeLots(item.id), beforeLots);
      expect((await logsFor(item.id)).length, beforeLogCount);
    });

    test('全部批次 0 庫存 → 拋 NoLotAvailableException，資料庫不變（m2）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        item.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      await itemRepo.adjustLotQuantity(lot.id, 0);
      final int beforeLogCount = (await logsFor(item.id)).length;

      await expectLater(
        itemRepo.consumeOneFefo(item.id),
        throwsA(isA<NoLotAvailableException>()),
      );
      expect(
        (await logsFor(item.id)).length,
        beforeLogCount,
        reason: '失敗的動作不得寫入稽核紀錄',
      );
    });
  });

  group('restockOne', () {
    test('加到無到期日批次並寫 RESTOCK log（delta +1、附 lot_id）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot early = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final ItemLot noExpiry = await itemRepo.addLot(item.id, quantity: 3);

      final QuantityChange change = await itemRepo.restockOne(item.id);

      expect(change.lotId, noExpiry.id);
      expect(change.previousQuantity, 3);
      expect(change.newQuantity, 4);

      final List<ItemLot> lots = await itemRepo.activeLots(item.id);
      final Map<String, double> byId = <String, double>{
        for (final ItemLot lot in lots) lot.id: lot.quantity,
      };
      expect(byId[noExpiry.id], 4);
      expect(byId[early.id], 2);

      final List<InventoryLog> logs = await logsFor(item.id);
      final InventoryLog restockLog = logs.last;
      expect(restockLog.actionType, 'RESTOCK');
      expect(restockLog.lotId, noExpiry.id);
      expect(restockLog.quantityDelta, 1);
    });

    test('皆有到期日時加到最晚批次', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot early = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );
      final ItemLot lateLot = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 12, 31),
      );

      final QuantityChange change = await itemRepo.restockOne(item.id);
      expect(change.lotId, lateLot.id);
      expect(change.lotId, isNot(early.id));
    });

    test('無批次 → 拋 NoLotAvailableException（訊息：尚無批次，請先新增批次）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '相簿');
      final int beforeLogCount = (await logsFor(item.id)).length;

      await expectLater(
        itemRepo.restockOne(item.id),
        throwsA(
          isA<NoLotAvailableException>().having(
            (NoLotAvailableException e) => e.message,
            'message',
            '尚無批次，請先新增批次',
          ),
        ),
      );
      expect((await logsFor(item.id)).length, beforeLogCount);
    });
  });

  group('undoQuantityChange', () {
    test('還原數量並寫 ADJUST log（note 為 undo）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );

      final QuantityChange consume = await itemRepo.consumeOneFefo(item.id);
      expect(
        await itemRepo.getLot(lot.id).then((ItemLot? l) => l!.quantity),
        1,
      );

      await itemRepo.undoQuantityChange(consume);

      final ItemLot restored = await itemRepo
          .getLot(lot.id)
          .then((ItemLot? l) => l!);
      expect(restored.quantity, 2);

      final List<InventoryLog> logs = await logsFor(item.id);
      final InventoryLog undoLog = logs.last;
      expect(undoLog.actionType, 'ADJUST');
      expect(undoLog.note, 'undo');
      expect(undoLog.lotId, lot.id);
      expect(undoLog.quantityDelta, 1); // 1 → 2
    });
  });

  group('markLotConsumed（m3：回傳交易內讀值的異動）', () {
    test('回傳 QuantityChange 並寫 CONSUME log；已為 0 時回 null（no-op）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );

      final QuantityChange? change = await itemRepo.markLotConsumed(lot.id);
      expect(change, isNotNull);
      expect(change!.lotId, lot.id);
      expect(change.previousQuantity, 2);
      expect(change.newQuantity, 0);

      final List<InventoryLog> logsAfterFirst = await logsFor(item.id);
      expect(logsAfterFirst.last.actionType, 'CONSUME');
      expect(logsAfterFirst.last.quantityDelta, -2);

      // 已為 0：no-op，回 null 且不寫 log。
      final QuantityChange? second = await itemRepo.markLotConsumed(lot.id);
      expect(second, isNull);
      expect((await logsFor(item.id)).length, logsAfterFirst.length);
    });
  });

  group('adjustLotQuantity(note:)（m3：回傳交易內讀值的異動）', () {
    test('帶 note 時寫入 log 的 note 欄位並回傳異動', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );

      final QuantityChange change = await itemRepo.adjustLotQuantity(
        lot.id,
        5,
        note: '盤點修正',
      );
      expect(change.previousQuantity, 2);
      expect(change.newQuantity, 5);

      final List<InventoryLog> logs = await logsFor(item.id);
      expect(logs.last.actionType, 'ADJUST');
      expect(logs.last.note, '盤點修正');
      expect(logs.last.quantityDelta, 3);
    });

    test('不帶 note 時 log 的 note 為 null（Phase 1 呼叫端向後相容）', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        item.id,
        quantity: 2,
        expiryDate: DateTime.utc(2026, 6, 1),
      );

      await itemRepo.adjustLotQuantity(lot.id, 3);

      final List<InventoryLog> logs = await logsFor(item.id);
      expect(logs.last.actionType, 'ADJUST');
      expect(logs.last.note, isNull);
    });
  });

  group('addLot 的 price 驗證', () {
    test('price 為負數或非有限值 → ArgumentError 且不建立', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
      final int beforeLots = await _countLots(db);

      for (final double? badPrice in <double?>[
        -1,
        double.nan,
        double.infinity,
      ]) {
        await expectLater(
          itemRepo.addLot(item.id, quantity: 1, price: badPrice),
          throwsA(isA<ArgumentError>()),
          reason: 'price = $badPrice 應被拒絕',
        );
      }
      expect(await _countLots(db), beforeLots);
    });
  });

  group('createItem（M5：firstLot 同交易建立）', () {
    test('帶 firstLot：物品與批次同交易建立，寫 CREATE + RESTOCK log', () async {
      final Node space = await newSpace('客廳');
      final Item item = await itemRepo.createItem(
        nodeId: space.id,
        name: '鮮奶',
        firstLot: const LotDraft(quantity: 5, expiryDate: null),
      );

      final List<ItemLot> lots = await itemRepo.activeLots(item.id);
      expect(lots, hasLength(1));
      expect(lots.single.quantity, 5);

      final List<InventoryLog> logs = await logsFor(item.id);
      expect(logs, hasLength(2));
      expect(logs[0].actionType, 'CREATE');
      expect(logs[1].actionType, 'RESTOCK');
      expect(logs[1].lotId, lots.single.id);
      expect(logs[1].quantityDelta, 5);
    });

    test('帶非法 firstLot（數量 0）→ 物品與批次皆未建立（DB 快照不變）', () async {
      final Node space = await newSpace('客廳');
      final int beforeItems = await _countItems(db);
      final int beforeLots = await _countLots(db);
      final int beforeLogs = await _countLogs(db);

      await expectLater(
        itemRepo.createItem(
          nodeId: space.id,
          name: '鮮奶',
          firstLot: const LotDraft(quantity: 0),
        ),
        throwsA(isA<InvalidQuantityException>()),
      );

      expect(await _countItems(db), beforeItems);
      expect(await _countLots(db), beforeLots);
      expect(await _countLogs(db), beforeLogs);
    });

    test('帶非法 firstLot（非有限數 NaN／Infinity）→ 拋例外且不建立', () async {
      final Node space = await newSpace('客廳');
      await expectLater(
        itemRepo.createItem(
          nodeId: space.id,
          name: '鮮奶',
          firstLot: const LotDraft(quantity: double.nan),
        ),
        throwsA(isA<InvalidQuantityException>()),
      );
      await expectLater(
        itemRepo.createItem(
          nodeId: space.id,
          name: '優格',
          firstLot: const LotDraft(quantity: double.infinity),
        ),
        throwsA(isA<InvalidQuantityException>()),
      );
      expect(await _countItems(db), 0);
      expect(await _countLots(db), 0);
    });

    test('firstLot 的 price 為負數或非有限值 → ArgumentError 且不建立', () async {
      final Node space = await newSpace('客廳');
      for (final double? badPrice in <double?>[
        -1,
        double.nan,
        double.infinity,
      ]) {
        await expectLater(
          itemRepo.createItem(
            nodeId: space.id,
            name: '鮮奶',
            firstLot: LotDraft(quantity: 1, price: badPrice),
          ),
          throwsA(isA<ArgumentError>()),
          reason: 'price = $badPrice 應被拒絕',
        );
      }
      expect(await _countItems(db), 0);
      expect(await _countLots(db), 0);
    });
  });

  test('getLot：作用中回傳、軟刪除後回 null（m6）', () async {
    final Node space = await newSpace('客廳');
    final Item item = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
    final ItemLot lot = await itemRepo.addLot(item.id, quantity: 2);

    final ItemLot? found = await itemRepo.getLot(lot.id);
    expect(found, isNotNull);
    expect(found!.id, lot.id);

    // 批次層級軟刪除（SQL 模擬歷史資料）→ getLot 回 null。
    await db.customUpdate(
      'UPDATE item_lots SET deleted_at = ? WHERE id = ?',
      variables: [
        Variable.withInt(t1.millisecondsSinceEpoch),
        Variable.withString(lot.id),
      ],
      updates: {db.itemLots},
    );
    expect(await itemRepo.getLot(lot.id), isNull);
  });
}

/// 各表的列數（DB 快照斷言用；表名寫死於各查詢，不使用字串內插）。
Future<int> _countItems(AppDatabase db) async {
  final QueryRow row = await db
      .customSelect('SELECT COUNT(*) AS cnt FROM items')
      .getSingle();
  return row.read<int>('cnt');
}

Future<int> _countLots(AppDatabase db) async {
  final QueryRow row = await db
      .customSelect('SELECT COUNT(*) AS cnt FROM item_lots')
      .getSingle();
  return row.read<int>('cnt');
}

Future<int> _countLogs(AppDatabase db) async {
  final QueryRow row = await db
      .customSelect('SELECT COUNT(*) AS cnt FROM inventory_logs')
      .getSingle();
  return row.read<int>('cnt');
}
