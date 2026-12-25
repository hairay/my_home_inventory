import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

/// 一筆 inventory_logs 的重點欄位。
typedef _LogRow = ({
  String itemId,
  String? lotId,
  String actionType,
  double? quantityDelta,
  String? fromNodeId,
  String? toNodeId,
  String? note,
});

Future<List<_LogRow>> _logsOf(AppDatabase db, {String? actionType}) async {
  final rows = await db
      .customSelect(
        'SELECT item_id, lot_id, action_type, quantity_delta, '
        'from_node_id, to_node_id, note '
        'FROM inventory_logs ORDER BY created_at, id',
      )
      .get();
  final logs = [
    for (final row in rows)
      (
        itemId: row.read<String>('item_id'),
        lotId: row.readNullable<String>('lot_id'),
        actionType: row.read<String>('action_type'),
        quantityDelta: row.readNullable<double>('quantity_delta'),
        fromNodeId: row.readNullable<String>('from_node_id'),
        toNodeId: row.readNullable<String>('to_node_id'),
        note: row.readNullable<String>('note'),
      ),
  ];
  return actionType == null
      ? logs
      : logs.where((log) => log.actionType == actionType).toList();
}

/// item 所有 lots 的 (id → (quantity, updated_at)) 快照（含已軟刪除）。
Future<Map<String, (double, int)>> _lotSnapshot(
  AppDatabase db,
  String itemId,
) async {
  final rows = await db
      .customSelect(
        'SELECT id, quantity, updated_at FROM item_lots '
        'WHERE item_id = ? ORDER BY id',
        variables: [drift.Variable.withString(itemId)],
      )
      .get();
  return {
    for (final row in rows)
      row.read<String>('id'): (
        row.read<double>('quantity'),
        row.read<int>('updated_at'),
      ),
  };
}

Future<ItemLot> _lotRow(AppDatabase db, String lotId) {
  return (db.select(
    db.itemLots,
  )..where((tbl) => tbl.id.equals(lotId))).getSingle();
}

/// 直接讀取資料庫中的 expiry_date 原始文字（驗證 'YYYY-MM-DD' 儲存格式）。
Future<String?> _lotExpiryText(AppDatabase db, String lotId) async {
  final rows = await db
      .customSelect(
        'SELECT expiry_date FROM item_lots WHERE id = ?',
        variables: [drift.Variable.withString(lotId)],
      )
      .get();
  return rows.single.readNullable<String>('expiry_date');
}

Future<int> _itemCount(AppDatabase db) async {
  final row = await db
      .customSelect('SELECT COUNT(*) AS count FROM items')
      .getSingle();
  return row.read<int>('count');
}

void main() {
  group('TC-LOT-01：同一鮮奶兩筆批次，扣減僅作用目標批次', () {
    late AppDatabase db;
    late DriftNodeRepository nodes;
    late DriftItemRepository items;
    late String milkId;
    late String l1;
    late String l2;

    setUp(() async {
      db = createTestDatabase();
      nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
      items = DriftItemRepository(db, clock: FixedClock(_t0));
      final space = await nodes.createSpace('廚房', TemplateType.fridge);
      final milk = await items.createItem(nodeId: space.id, name: '鮮奶');
      milkId = milk.id;
      l1 = (await items.addLot(
        milk.id,
        expiryDate: DateTime.utc(2026, 12, 26),
      )).id;
      l2 = (await items.addLot(
        milk.id,
        quantity: 2,
        expiryDate: DateTime.utc(2027, 1, 2),
      )).id;
    });

    test('左滑用完 L1：L1=0、L2 仍為 2、總量 2、CONSUME log 記 L1 與 −1、日期以文字儲存', () async {
      expect(await items.totalQuantity(milkId), 3.0);

      await items.consumeLot(l1);

      final lots = await items.activeLots(milkId);
      expect(lots, hasLength(2));
      expect(lots.firstWhere((lot) => lot.id == l1).quantity, 0.0);
      expect(lots.firstWhere((lot) => lot.id == l2).quantity, 2.0);
      expect(await items.totalQuantity(milkId), 2.0);

      // expiry_date 以 'YYYY-MM-DD' 文字儲存（DATABASE_DESIGN.md 時間格式）。
      expect(await _lotExpiryText(db, l2), '2027-01-02');
      expect(await _lotExpiryText(db, l1), '2026-12-26');

      final consumeLogs = await _logsOf(db, actionType: 'CONSUME');
      expect(consumeLogs, hasLength(1));
      expect(consumeLogs.single.itemId, milkId);
      expect(consumeLogs.single.lotId, l1);
      expect(consumeLogs.single.quantityDelta, -1.0);
    });

    test('再次 consumeLot(L1) 拋 InvalidQuantityException 且 DB 快照不變', () async {
      await items.consumeLot(l1);
      final snapshot = await _lotSnapshot(db, milkId);
      final logCount = (await _logsOf(db)).length;

      await expectLater(
        items.consumeLot(l1),
        throwsA(
          isA<InvalidQuantityException>().having(
            (error) => error.message,
            'message',
            contains('不足以扣減'),
          ),
        ),
      );

      expect(await _lotSnapshot(db, milkId), snapshot);
      expect(await _logsOf(db), hasLength(logCount));
    });

    test('consumeLot 與 adjustLotQuantity 拒絕 NaN 與 Infinity', () async {
      final snapshot = await _lotSnapshot(db, milkId);
      final logCount = (await _logsOf(db)).length;

      for (final invalid in [double.nan, double.infinity]) {
        await expectLater(
          items.consumeLot(l2, quantity: invalid),
          throwsA(isA<InvalidQuantityException>()),
        );
        await expectLater(
          items.adjustLotQuantity(l2, invalid),
          throwsA(isA<InvalidQuantityException>()),
        );
      }

      expect(await _lotSnapshot(db, milkId), snapshot);
      expect(await _logsOf(db), hasLength(logCount));
    });

    test('consumeLot(L2, quantity: 3) 超扣拋例外且 L2 仍為 2', () async {
      await expectLater(
        items.consumeLot(l2, quantity: 3),
        throwsA(isA<InvalidQuantityException>()),
      );
      expect((await _lotRow(db, l2)).quantity, 2.0);
      expect(await _logsOf(db, actionType: 'CONSUME'), isEmpty);
    });

    test(
      'adjustLotQuantity(L2, 1) → 數量 1 且 ADJUST log delta −1；負數量被拒',
      () async {
        await items.adjustLotQuantity(l2, 1);

        expect((await _lotRow(db, l2)).quantity, 1.0);
        final adjustLogs = await _logsOf(db, actionType: 'ADJUST');
        expect(adjustLogs, hasLength(1));
        expect(adjustLogs.single.lotId, l2);
        expect(adjustLogs.single.quantityDelta, -1.0);

        await expectLater(
          items.adjustLotQuantity(l2, -0.5),
          throwsA(isA<InvalidQuantityException>()),
        );
        expect((await _lotRow(db, l2)).quantity, 1.0);
      },
    );

    test('addLot 寫 RESTOCK log（delta = +數量）；0 與負數量被拒', () async {
      final restocked = await items.addLot(milkId, quantity: 4);
      final restockForLot = (await _logsOf(
        db,
        actionType: 'RESTOCK',
      )).where((log) => log.lotId == restocked.id).toList();
      expect(restockForLot, hasLength(1));
      expect(restockForLot.single.quantityDelta, 4.0);
      expect(restockForLot.single.itemId, milkId);
      expect(await items.totalQuantity(milkId), 7.0);

      await expectLater(
        items.addLot(milkId, quantity: 0),
        throwsA(isA<InvalidQuantityException>()),
      );
      await expectLater(
        items.addLot(milkId, quantity: -2),
        throwsA(isA<InvalidQuantityException>()),
      );
      await expectLater(
        items.consumeLot(l2, quantity: 0),
        throwsA(isA<InvalidQuantityException>()),
      );
      // 被拒的呼叫不應留下任何批次或 log：CREATE + RESTOCK×3。
      expect((await _lotSnapshot(db, milkId)).length, 3);
      expect(await _logsOf(db), hasLength(4));
    });

    test('markLotConsumed 以現量為扣減量；數量 0 時為無操作', () async {
      await items.markLotConsumed(l2);

      expect((await _lotRow(db, l2)).quantity, 0.0);
      final consumeLogs = await _logsOf(db, actionType: 'CONSUME');
      expect(consumeLogs, hasLength(1));
      expect(consumeLogs.single.lotId, l2);
      expect(consumeLogs.single.quantityDelta, -2.0);

      final snapshot = await _lotSnapshot(db, milkId);
      await items.markLotConsumed(l2);
      expect(await _lotSnapshot(db, milkId), snapshot);
      expect(await _logsOf(db, actionType: 'CONSUME'), hasLength(1));
    });

    test('activeLots 依到期日升冪（null 最後）；totalQuantity 排除已軟刪除批次', () async {
      final noExpiry = await items.addLot(milkId);
      final later = await items.addLot(
        milkId,
        expiryDate: DateTime.utc(2027, 3, 1),
      );

      final lots = await items.activeLots(milkId);
      expect(lots.map((lot) => lot.id).toList(), [
        l1,
        l2,
        later.id,
        noExpiry.id,
      ]);
      expect(await items.totalQuantity(milkId), 5.0);

      // 直接 SQL 軟刪除一批（模擬批次層級的刪除狀態）：
      // activeLots / totalQuantity 都必須排除它。
      await db.customStatement(
        'UPDATE item_lots SET deleted_at = 99 WHERE id = ?',
        [later.id],
      );
      expect((await items.activeLots(milkId)).map((lot) => lot.id).toList(), [
        l1,
        l2,
        noExpiry.id,
      ]);
      expect(await items.totalQuantity(milkId), 4.0);
    });

    test('批次不存在或已軟刪除 → EntityNotFoundException', () async {
      await expectLater(
        items.consumeLot('ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );
      await expectLater(
        items.adjustLotQuantity('ghost', 1),
        throwsA(isA<EntityNotFoundException>()),
      );
      await expectLater(
        items.markLotConsumed('ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );

      await db.customStatement(
        'UPDATE item_lots SET deleted_at = 99 WHERE id = ?',
        [l1],
      );
      await expectLater(
        items.consumeLot(l1),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test('addLot 的日期與 OCR 信心等級以正確儲存值寫入；負單價被拒', () async {
      final lot = await items.addLot(
        milkId,
        quantity: 2,
        price: 59.5,
        purchaseDate: DateTime.utc(2026, 12, 20),
        expiryDate: DateTime.utc(2026, 12, 27),
        expiryNeedsConfirm: true,
        ocrConfidence: OcrConfidence.medium,
      );

      expect(lot.quantity, 2.0);
      expect(lot.price, 59.5);
      expect(lot.purchaseDate, '2026-12-20');
      expect(lot.expiryDate, '2026-12-27');
      expect(lot.expiryNeedsConfirm, isTrue);
      expect(lot.ocrConfidence, 'MEDIUM');

      await expectLater(items.addLot(milkId, price: -5), throwsArgumentError);
    });
  });

  group('TC-BAR-03：兩項物品共用相同商品條碼', () {
    test('兩筆皆可儲存並依 name, id 穩定排序；軟刪除後 1 筆、還原後 2 筆', () async {
      final db = createTestDatabase();
      final nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
      final items = DriftItemRepository(db, clock: FixedClock(_t0));
      final trash = DriftTrashRepository(db, clock: FixedClock(_t0));
      final space = await nodes.createSpace('儲藏室', TemplateType.pantry);

      // 先建 B 再建 A，證明排序依名稱而非插入順序（'豆漿A' < '豆漿B'）。
      final b = await items.createItem(
        nodeId: space.id,
        name: '豆漿B',
        barcode: '4710001234567',
      );
      final a = await items.createItem(
        nodeId: space.id,
        name: '豆漿A',
        barcode: '4710001234567',
      );
      // 不同條碼的對照組，不應混入。
      await items.createItem(
        nodeId: space.id,
        name: '豆漿C',
        barcode: '4719999999999',
      );

      var found = await items.findByBarcode('  4710001234567  ');
      expect(found.map((item) => item.id).toList(), [a.id, b.id]);

      // 軟刪除其中一筆 → 只回 1 筆。
      final deleted = await trash.softDeleteItem(a.id);
      found = await items.findByBarcode('4710001234567');
      expect(found.map((item) => item.id).toList(), [b.id]);

      // 整批還原 → 兩筆皆回。
      await trash.restoreBatch(deleted.batchId);
      found = await items.findByBarcode('4710001234567');
      expect(found.map((item) => item.id).toSet(), {a.id, b.id});

      // trim 後為空 → []。
      expect(await items.findByBarcode('   '), isEmpty);
      expect(await items.findByBarcode(''), isEmpty);

      // 不同條碼不混入。
      expect((await items.findByBarcode('4710001234567')).length, 2);
      expect((await items.findByBarcode('4719999999999')).length, 1);
      expect(await items.findByBarcode('999'), isEmpty);
    });
  });

  group('createItem / updateItem 與 FTS、稽核 log', () {
    late AppDatabase db;
    late DriftNodeRepository nodes;
    late DriftItemRepository items;
    late DriftSearchRepository search;
    late String spaceId;

    setUp(() async {
      db = createTestDatabase();
      nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
      items = DriftItemRepository(db, clock: FixedClock(_t0));
      search = DriftSearchRepository(db);
      spaceId = (await nodes.createSpace('書房', TemplateType.bookshelf)).id;
    });

    test('createItem 後不經 rebuild 即可被 search 命中，並寫入 CREATE log', () async {
      final item = await items.createItem(
        nodeId: spaceId,
        name: '防水相機',
        notes: '與備用電池一起收',
      );

      final hits = await search.search('防水相機');
      expect(hits, hasLength(1));
      expect(hits.single.itemId, item.id);
      expect(hits.single.locationPath, '書房');

      final createLogs = await _logsOf(db, actionType: 'CREATE');
      expect(createLogs, hasLength(1));
      expect(createLogs.single.itemId, item.id);
      expect(createLogs.single.lotId, isNull);
    });

    test('updateItem 改名：新名稱可搜尋、舊名稱查無、未提供欄位保留、UPDATE log', () async {
      final item = await items.createItem(
        nodeId: spaceId,
        name: '防水相機',
        notes: '原筆記',
      );
      await items.updateItem(
        item.id,
        name: '  潛水相機  ',
        minQuantity: 2,
        remindDaysBefore: 7,
      );

      // 名稱 trim 後儲存，FTS 立即反映。
      final reloaded = await items.getItem(item.id);
      expect(reloaded!.name, '潛水相機');
      expect(reloaded.minQuantity, 2.0);
      expect(reloaded.remindDaysBefore, 7);
      expect(await search.search('潛水相機'), hasLength(1));
      expect(await search.search('防水相機'), isEmpty);

      // 只更新名稱時，notes 與其他欄位不被覆蓋。
      await items.updateItem(item.id, name: '潛水相機 Pro');
      final after = await items.getItem(item.id);
      expect(after!.notes, '原筆記');
      expect(after.minQuantity, 2.0);

      final updateLogs = await _logsOf(db, actionType: 'UPDATE');
      expect(updateLogs, hasLength(2));
      expect(updateLogs.every((log) => log.itemId == item.id), isTrue);
    });

    test('updateItem 邊界：名稱空白／remindDaysBefore 超界／minQuantity 負值拋 ArgumentError；item 不存在或已軟刪除拋 EntityNotFoundException', () async {
      final item = await items.createItem(nodeId: spaceId, name: '相機');

      await expectLater(
        items.updateItem(item.id, name: '   '),
        throwsArgumentError,
      );
      await expectLater(
        items.updateItem(item.id, remindDaysBefore: 0),
        throwsArgumentError,
      );
      await expectLater(
        items.updateItem(item.id, remindDaysBefore: 31),
        throwsArgumentError,
      );
      await expectLater(
        items.updateItem(item.id, minQuantity: -1),
        throwsArgumentError,
      );
      await expectLater(
        items.updateItem('ghost', name: 'X'),
        throwsA(isA<EntityNotFoundException>()),
      );
      // 拒絕的呼叫不產生 UPDATE log。
      expect(await _logsOf(db, actionType: 'UPDATE'), isEmpty);

      final trash = DriftTrashRepository(db, clock: FixedClock(_t0));
      await trash.softDeleteItem(item.id);
      await expectLater(
        items.updateItem(item.id, name: 'X'),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test('createItem 邊界：節點不存在／已軟刪除拋 EntityNotFoundException；參數不合法拋 ArgumentError，且不寫入任何列', () async {
      await expectLater(
        items.createItem(nodeId: 'ghost', name: 'X'),
        throwsA(
          isA<EntityNotFoundException>()
              .having((error) => error.entityType, 'entityType', 'Node')
              .having((error) => error.id, 'id', 'ghost'),
        ),
      );

      final box = await nodes.createContainer(
        spaceId,
        '箱子',
        TemplateType.movingBox,
      );
      final trash = DriftTrashRepository(db, clock: FixedClock(_t0));
      await trash.softDeleteSubtree(box.id);
      await expectLater(
        items.createItem(nodeId: box.id, name: 'X'),
        throwsA(isA<EntityNotFoundException>()),
      );

      await expectLater(
        items.createItem(nodeId: spaceId, name: '   '),
        throwsArgumentError,
      );
      for (final invalid in [0, 31]) {
        await expectLater(
          items.createItem(
            nodeId: spaceId,
            name: 'X',
            remindDaysBefore: invalid,
          ),
          throwsArgumentError,
        );
      }
      await expectLater(
        items.createItem(nodeId: spaceId, name: 'X', minQuantity: -0.5),
        throwsArgumentError,
      );

      expect(await _itemCount(db), 0);
      expect(await _logsOf(db), isEmpty);
    });
  });

  group('moveItem', () {
    test(
      'node_id 更新、MOVE log 含 from/to、FTS location_path 更新；移至原地為 no-op',
      () async {
        final db = createTestDatabase();
        final nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
        final items = DriftItemRepository(db, clock: FixedClock(_t0));
        final search = DriftSearchRepository(db);
        final living = await nodes.createSpace('客廳', TemplateType.collection);
        final study = await nodes.createSpace('書房', TemplateType.bookshelf);
        final item = await items.createItem(nodeId: living.id, name: '防水相機');

        await items.moveItem(item.id, study.id);

        final reloaded = await items.getItem(item.id);
        expect(reloaded!.nodeId, study.id);

        final hits = await search.search('防水相機');
        expect(hits, hasLength(1));
        expect(hits.single.nodeId, study.id);
        expect(hits.single.locationPath, '書房');

        final moveLogs = await _logsOf(db, actionType: 'MOVE');
        expect(moveLogs, hasLength(1));
        expect(moveLogs.single.itemId, item.id);
        expect(moveLogs.single.fromNodeId, living.id);
        expect(moveLogs.single.toNodeId, study.id);

        // 移至目前節點為 no-op：無寫入、無新 log。
        await items.moveItem(item.id, study.id);
        expect(await _logsOf(db, actionType: 'MOVE'), hasLength(1));
      },
    );

    test('新節點不存在或已軟刪除 → EntityNotFoundException，item 不變', () async {
      final db = createTestDatabase();
      final nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
      final items = DriftItemRepository(db, clock: FixedClock(_t0));
      final trash = DriftTrashRepository(db, clock: FixedClock(_t0));
      final space = await nodes.createSpace('客廳', TemplateType.collection);
      final box = await nodes.createContainer(
        space.id,
        '箱子',
        TemplateType.movingBox,
      );
      final item = await items.createItem(nodeId: space.id, name: '相機');

      await expectLater(
        items.moveItem(item.id, 'ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );
      await trash.softDeleteSubtree(box.id);
      await expectLater(
        items.moveItem(item.id, box.id),
        throwsA(isA<EntityNotFoundException>()),
      );

      expect((await items.getItem(item.id))!.nodeId, space.id);
      expect(await _logsOf(db, actionType: 'MOVE'), isEmpty);
    });
  });

  group('getItem 與軟刪除互動', () {
    test('作用中回傳 item；已軟刪除與不存在回傳 null', () async {
      final db = createTestDatabase();
      final nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
      final items = DriftItemRepository(db, clock: FixedClock(_t0));
      final trash = DriftTrashRepository(db, clock: FixedClock(_t0));
      final space = await nodes.createSpace('客廳', TemplateType.collection);
      final item = await items.createItem(nodeId: space.id, name: '相機');

      expect((await items.getItem(item.id))!.name, '相機');
      expect(await items.getItem('ghost'), isNull);

      await trash.softDeleteItem(item.id);
      expect(await items.getItem(item.id), isNull);
    });
  });
}
