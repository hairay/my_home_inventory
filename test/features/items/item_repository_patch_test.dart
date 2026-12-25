import 'package:drift/drift.dart' show QueryRow, Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/item_patch.dart';
import 'package:my_home_inventory/features/items/domain/lot_patch.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// patchItem／updateLot／confirmLotExpiry／watchLogs 的資料層測試：
/// present／absent 語意、驗證失敗不變動、稽核 log 與 FTS 即時更新。
final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

void main() {
  late AppDatabase db;
  late DriftItemRepository items;
  late DriftNodeRepository nodes;
  late DriftSearchRepository search;
  late String spaceId;

  setUp(() async {
    db = createTestDatabase();
    items = DriftItemRepository(db, clock: FixedClock(_t0));
    nodes = DriftNodeRepository(db, clock: FixedClock(_t0));
    search = DriftSearchRepository(db);
    spaceId = (await nodes.createSpace('書房', TemplateType.bookshelf)).id;
  });

  /// 依插入順序（created_at, rowid）讀取全部稽核紀錄；rowid 以原生 SQL
  /// 取用，作為同毫秒（FixedClock）下穩定的插入順序收尾。
  Future<List<InventoryLog>> logsOf({String? actionType}) async {
    final rows = await db
        .customSelect(
          'SELECT id, item_id, lot_id, action_type, quantity_delta, '
          'from_node_id, to_node_id, note, actor_id, created_at '
          'FROM inventory_logs ORDER BY created_at, rowid',
        )
        .get();
    final List<InventoryLog> logs = <InventoryLog>[
      for (final QueryRow row in rows)
        InventoryLog(
          id: row.read<String>('id'),
          itemId: row.read<String>('item_id'),
          actionType: row.read<String>('action_type'),
          createdAt: row.read<int>('created_at'),
          lotId: row.readNullable<String>('lot_id'),
          quantityDelta: row.readNullable<double>('quantity_delta'),
          fromNodeId: row.readNullable<String>('from_node_id'),
          toNodeId: row.readNullable<String>('to_node_id'),
          note: row.readNullable<String>('note'),
          actorId: row.readNullable<String>('actor_id'),
        ),
    ];
    return actionType == null
        ? logs
        : logs
              .where((InventoryLog log) => log.actionType == actionType)
              .toList();
  }

  Future<Item?> itemRow(String id) async {
    return (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<ItemLot?> lotRow(String id) async {
    return (db.select(
      db.itemLots,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  group('patchItem', () {
    test('設定欄位：warrantyDate／url／loanedTo／loanedDate／unit／minQuantity／remindDays 全部落庫', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '相機');
      await items.patchItem(
        item.id,
        ItemPatch(
          warrantyDate: Value(DateTime.utc(2027, 5, 1)),
          loanedDate: Value(DateTime.utc(2026, 1, 2)),
          url: Value('https://example.com/camera'),
          loanedTo: Value('阿明'),
          unit: Value('台'),
          minQuantity: Value(1.5),
          remindDaysBefore: Value(14),
        ),
      );

      final Item? row = await itemRow(item.id);
      expect(row!.warrantyDate, '2027-05-01');
      expect(row.loanedDate, '2026-01-02');
      expect(row.url, 'https://example.com/camera');
      expect(row.loanedTo, '阿明');
      expect(row.unit, '台');
      expect(row.minQuantity, 1.5);
      expect(row.remindDaysBefore, 14);
      // 一筆 UPDATE log、updated_at bump。
      final List<InventoryLog> updates = await logsOf(actionType: 'UPDATE');
      expect(updates, hasLength(1));
      expect(updates.single.itemId, item.id);
      expect(row.updatedAt, _t0.millisecondsSinceEpoch);
    });

    test('清空為 null：notes／barcode／warrantyDate 以 Value(null) 清空', () async {
      final Item item = await items.createItem(
        nodeId: spaceId,
        name: '相機',
        barcode: '4719999999999',
        notes: '與備用電池一起收',
      );
      await items.patchItem(
        item.id,
        ItemPatch(warrantyDate: Value(DateTime.utc(2027, 1, 1))),
      );
      expect((await itemRow(item.id))!.warrantyDate, '2027-01-01');

      // 一次清空三個欄位。
      await items.patchItem(
        item.id,
        const ItemPatch(
          notes: Value<String?>(null),
          barcode: Value<String?>(null),
          warrantyDate: Value<DateTime?>(null),
        ),
      );
      final Item? row = await itemRow(item.id);
      expect(row!.notes, isNull);
      expect(row.barcode, isNull);
      expect(row.warrantyDate, isNull);
    });

    test('只 patch 名稱：notes／warranty_date 等其他欄位完全不變，FTS 新名稱可搜尋', () async {
      final Item item = await items.createItem(
        nodeId: spaceId,
        name: '防水相機',
        notes: '放在防水袋',
      );
      await items.patchItem(
        item.id,
        ItemPatch(warrantyDate: Value(DateTime.utc(2027, 5, 1))),
      );

      await items.patchItem(item.id, const ItemPatch(name: Value('潛水相機')));

      final Item? row = await itemRow(item.id);
      expect(row!.name, '潛水相機');
      expect(row.notes, '放在防水袋');
      expect(row.warrantyDate, '2027-05-01');
      // FTS：新名稱查得到、舊名稱查無。
      expect(await search.search('潛水相機'), hasLength(1));
      expect(await search.search('防水相機'), isEmpty);
    });

    test('patch notes 後 FTS 立即反映（備註可被搜尋／清空後查無）', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '相機');
      await items.patchItem(item.id, const ItemPatch(notes: Value('與備用電池一起收')));
      expect(await search.search('備用電池'), hasLength(1));

      await items.patchItem(
        item.id,
        const ItemPatch(notes: Value<String?>(null)),
      );
      expect(await search.search('備用電池'), isEmpty);
    });

    test('驗證失敗（空白名稱／提醒天數超界／門檻負數或非有限值）→ DB 不變、不寫 UPDATE log', () async {
      final Item item = await items.createItem(
        nodeId: spaceId,
        name: '相機',
        notes: '原筆記',
      );
      await items.patchItem(
        item.id,
        ItemPatch(warrantyDate: Value(DateTime.utc(2027, 5, 1))),
      );
      final int logsBefore = (await logsOf(actionType: 'UPDATE')).length;

      await expectLater(
        items.patchItem(item.id, const ItemPatch(name: Value('   '))),
        throwsArgumentError,
      );
      await expectLater(
        items.patchItem(item.id, const ItemPatch(remindDaysBefore: Value(31))),
        throwsArgumentError,
      );
      await expectLater(
        items.patchItem(item.id, const ItemPatch(remindDaysBefore: Value(0))),
        throwsArgumentError,
      );
      await expectLater(
        items.patchItem(item.id, const ItemPatch(minQuantity: Value(-1))),
        throwsArgumentError,
      );
      // NaN／Infinity 一律拒絕（有限值檢查）。
      await expectLater(
        items.patchItem(
          item.id,
          const ItemPatch(minQuantity: Value(double.nan)),
        ),
        throwsArgumentError,
      );
      await expectLater(
        items.patchItem(
          item.id,
          const ItemPatch(minQuantity: Value(double.infinity)),
        ),
        throwsArgumentError,
      );

      final Item? row = await itemRow(item.id);
      expect(row!.name, '相機');
      expect(row.notes, '原筆記');
      expect(row.warrantyDate, '2027-05-01');
      expect((await logsOf(actionType: 'UPDATE')), hasLength(logsBefore));
    });

    test('目標不存在／已軟刪除 → EntityNotFoundException', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '相機');
      await expectLater(
        items.patchItem('ghost', const ItemPatch(name: Value('X'))),
        throwsA(isA<EntityNotFoundException>()),
      );
      await DriftTrashRepository(
        db,
        clock: FixedClock(_t0),
      ).softDeleteItem(item.id);
      await expectLater(
        items.patchItem(item.id, const ItemPatch(name: Value('X'))),
        throwsA(isA<EntityNotFoundException>()),
      );
    });

    test(
      '空白 patch 沿用 updateItem 契約：仍 bump updated_at 並寫一筆 UPDATE log',
      () async {
        final Item item = await items.createItem(nodeId: spaceId, name: '相機');
        await items.patchItem(item.id, const ItemPatch());
        final Item? row = await itemRow(item.id);
        expect(row!.updatedAt, _t0.millisecondsSinceEpoch);
        expect(await logsOf(actionType: 'UPDATE'), hasLength(1));
      },
    );

    test('updateItem 委派 patchItem：行為不變（名稱 trim、未提供欄位保留、UPDATE log）', () async {
      final Item item = await items.createItem(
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
      final Item? row = await itemRow(item.id);
      expect(row!.name, '潛水相機');
      expect(row.minQuantity, 2.0);
      expect(row.remindDaysBefore, 7);
      expect(row.notes, '原筆記');
      expect(await search.search('潛水相機'), hasLength(1));
      expect(await logsOf(actionType: 'UPDATE'), hasLength(1));

      // 舊簽名傳 null = 不變更（absent），不會誤清欄位。
      await items.updateItem(item.id, name: '潛水相機 Pro');
      final Item? after = await itemRow(item.id);
      expect(after!.notes, '原筆記');
      expect(after.minQuantity, 2.0);
    });
  });

  group('updateLot', () {
    test('改到期日／單價／確認旗標：只更新 present 欄位、log note 列出變更欄位', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '鮮奶');
      final ItemLot lot = await items.addLot(
        item.id,
        quantity: 2,
        price: 49,
        purchaseDate: DateTime.utc(2026, 1, 10),
        expiryDate: DateTime.utc(2026, 1, 18),
      );

      await items.updateLot(
        lot.id,
        LotPatch(
          expiryDate: Value(DateTime.utc(2026, 2, 1)),
          price: Value(59.5),
          expiryNeedsConfirm: Value(true),
        ),
      );

      final ItemLot? row = await lotRow(lot.id);
      expect(row!.expiryDate, '2026-02-01');
      expect(row.price, 59.5);
      expect(row.expiryNeedsConfirm, isTrue);
      // present 之外的欄位不變。
      expect(row.purchaseDate, '2026-01-10');
      expect(row.quantity, 2);

      final List<InventoryLog> updates = await logsOf(actionType: 'UPDATE');
      expect(updates, hasLength(1));
      expect(updates.single.lotId, lot.id);
      expect(updates.single.note, 'expiry_date,expiry_needs_confirm,price');

      // 再確認旗標歸 0：note 只列變更欄位。
      await items.updateLot(
        lot.id,
        const LotPatch(expiryNeedsConfirm: Value(false)),
      );
      final List<InventoryLog> updates2 = await logsOf(actionType: 'UPDATE');
      expect(updates2, hasLength(2));
      expect(updates2.last.note, 'expiry_needs_confirm');
    });

    test('清空到期日／單價（Value(null)）與購買日期', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '醬料');
      final ItemLot lot = await items.addLot(
        item.id,
        price: 120,
        purchaseDate: DateTime.utc(2026, 1, 5),
        expiryDate: DateTime.utc(2026, 8, 1),
      );
      await items.updateLot(
        lot.id,
        const LotPatch(
          expiryDate: Value<DateTime?>(null),
          price: Value<double?>(null),
          purchaseDate: Value<DateTime?>(null),
        ),
      );
      final ItemLot? row = await lotRow(lot.id);
      expect(row!.expiryDate, isNull);
      expect(row.price, isNull);
      expect(row.purchaseDate, isNull);
    });

    test(
      '空白 patch 沿用 ItemPatch 契約：仍 bump updated_at 並寫一筆 note 為空字串的 UPDATE log',
      () async {
        final Item item = await items.createItem(nodeId: spaceId, name: '醬料');
        final ItemLot lot = await items.addLot(item.id, price: 120);

        await items.updateLot(lot.id, const LotPatch());

        final ItemLot? row = await lotRow(lot.id);
        expect(row!.updatedAt, _t0.millisecondsSinceEpoch);
        // 批次欄位本身不變。
        expect(row.price, 120);
        final List<InventoryLog> updates = await logsOf(actionType: 'UPDATE');
        expect(updates, hasLength(1));
        expect(updates.single.lotId, lot.id);
        expect(updates.single.note, '');
      },
    );

    test('驗證失敗（負單價／NaN／Infinity）→ ArgumentError，DB 不變、不寫 log', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '醬料');
      final ItemLot lot = await items.addLot(item.id, price: 120);
      final int logsBefore = (await logsOf(actionType: 'UPDATE')).length;

      await expectLater(
        items.updateLot(lot.id, const LotPatch(price: Value(-5))),
        throwsArgumentError,
      );
      await expectLater(
        items.updateLot(lot.id, const LotPatch(price: Value(double.nan))),
        throwsArgumentError,
      );
      await expectLater(
        items.updateLot(lot.id, const LotPatch(price: Value(double.infinity))),
        throwsArgumentError,
      );

      final ItemLot? row = await lotRow(lot.id);
      expect(row!.price, 120);
      expect((await logsOf(actionType: 'UPDATE')), hasLength(logsBefore));

      // 批次不存在 → EntityNotFoundException。
      await expectLater(
        items.updateLot('ghost', const LotPatch(price: Value(9))),
        throwsA(isA<EntityNotFoundException>()),
      );
    });
  });

  group('confirmLotExpiry', () {
    test('旗標歸 false 並寫入 note=confirm_expiry 的 UPDATE log', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '鮮奶');
      final ItemLot lot = await items.addLot(
        item.id,
        expiryDate: DateTime.utc(2026, 1, 18),
        expiryNeedsConfirm: true,
      );
      expect((await lotRow(lot.id))!.expiryNeedsConfirm, isTrue);

      await items.confirmLotExpiry(lot.id);

      final ItemLot? row = await lotRow(lot.id);
      expect(row!.expiryNeedsConfirm, isFalse);
      // 到期日本身不變。
      expect(row.expiryDate, '2026-01-18');

      final List<InventoryLog> updates = await logsOf(actionType: 'UPDATE');
      expect(updates, hasLength(1));
      expect(updates.single.lotId, lot.id);
      expect(updates.single.note, 'confirm_expiry');

      // 批次不存在 → EntityNotFoundException、不寫 log。
      await expectLater(
        items.confirmLotExpiry('ghost'),
        throwsA(isA<EntityNotFoundException>()),
      );
      expect(await logsOf(actionType: 'UPDATE'), hasLength(1));
    });
  });

  group('watchLogs', () {
    test('最新在前、limit 限制筆數、新動作後發出新值', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '鮮奶');
      final ItemLot lot1 = await items.addLot(item.id, quantity: 2);
      final ItemLot lot2 = await items.addLot(item.id, quantity: 3);
      await items.patchItem(item.id, const ItemPatch(unit: Value('瓶')));

      // 全部紀錄：最新在前（UPDATE → RESTOCK(lot2) → RESTOCK(lot1) →
      // CREATE）。
      final watcher = StreamWatcher<List<InventoryLog>>(
        items.watchLogs(item.id),
      );
      addTearDown(watcher.dispose);
      final List<InventoryLog> initial = await watcher.next();
      expect(initial, hasLength(4));
      expect(initial[0].actionType, 'UPDATE');
      expect(initial[1].actionType, 'RESTOCK');
      expect(initial[1].lotId, lot2.id);
      expect(initial[2].actionType, 'RESTOCK');
      expect(initial[2].lotId, lot1.id);
      expect(initial[3].actionType, 'CREATE');

      // limit：只回最新的 N 筆。
      final List<InventoryLog> limited = await items
          .watchLogs(item.id, limit: 2)
          .first;
      expect(limited, hasLength(2));
      expect(limited[0].actionType, 'UPDATE');
      expect(limited[1].actionType, 'RESTOCK');

      // 新動作（扣減）→ stream 發出新值，且新紀錄排最前。
      final Future<List<InventoryLog>> afterConsume = watcher.next();
      await items.consumeLot(lot1.id, quantity: 1);
      final List<InventoryLog> next = await afterConsume;
      expect(next, hasLength(5));
      expect(next[0].actionType, 'CONSUME');
      expect(next[0].lotId, lot1.id);
      expect(next[0].quantityDelta, -1);
    });

    test('物品軟刪除後 watchLogs 仍發出完整歷史（SOFT_DELETE／RESTOCK／CREATE，最新在前）', () async {
      final Item item = await items.createItem(nodeId: spaceId, name: '相機');
      await items.addLot(item.id, quantity: 2);

      final watcher = StreamWatcher<List<InventoryLog>>(
        items.watchLogs(item.id),
      );
      addTearDown(watcher.dispose);
      final List<InventoryLog> initial = await watcher.next();
      expect(
        initial.map((InventoryLog log) => log.actionType).toList(),
        <String>['RESTOCK', 'CREATE'],
      );

      // 軟刪除物品（FTS 列移除、物品標記 deleted_at）→ 異動紀錄
      // （稽核軌跡）不受影響，且即時發出 SOFT_DELETE。
      final Future<List<InventoryLog>> afterDelete = watcher.next();
      await DriftTrashRepository(
        db,
        clock: FixedClock(_t0),
      ).softDeleteItem(item.id);
      final List<InventoryLog> logs = await afterDelete;
      expect(logs.map((InventoryLog log) => log.actionType).toList(), <String>[
        'SOFT_DELETE',
        'RESTOCK',
        'CREATE',
      ]);
      // SOFT_DELETE 的 note 帶 delete_batch id，供整批還原對照。
      expect(logs.first.note, startsWith('batch:'));
      expect(logs.first.itemId, item.id);
    });
  });
}
