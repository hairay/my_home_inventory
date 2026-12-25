import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/stream_watcher.dart';
import '../../helpers/test_database.dart';

/// 首頁待辦相關的 Repository 測試：`watchDueLotCandidates` 納入／排除
/// 規則與 live 更新、`snoozeLotUntil`／`clearSnooze` 的 DB 值與稽核
/// log、`watchLowStockItems` 的門檻比較。「今天」固定為 2026-01-15。
void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 15, 8, 30);
  const String todayIso = '2026-01-15';

  late AppDatabase db;
  late DriftItemRepository itemRepo;
  late DriftNodeRepository nodeRepo;
  late DriftTrashRepository trashRepo;
  late Node fridge;

  setUp(() async {
    db = createTestDatabase();
    itemRepo = DriftItemRepository(db, clock: FixedClock(t0));
    nodeRepo = DriftNodeRepository(db, clock: FixedClock(t0));
    trashRepo = DriftTrashRepository(db, clock: FixedClock(t0));
    final Node space = await nodeRepo.createSpace('客廳', TemplateType.custom);
    fridge = await nodeRepo.createContainer(
      space.id,
      '冰箱',
      TemplateType.custom,
    );
  });

  Future<Item> seedItem(
    String name, {
    double? minQuantity,
    int? remindDaysBefore,
  }) {
    return itemRepo.createItem(
      nodeId: fridge.id,
      name: name,
      minQuantity: minQuantity,
      remindDaysBefore: remindDaysBefore,
    );
  }

  Future<List<InventoryLog>> logsOf(String itemId) {
    return (db.select(db.inventoryLogs)
          ..where((tbl) => tbl.itemId.equals(itemId))
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.createdAt),
            (tbl) => OrderingTerm.asc(tbl.rowId),
          ]))
        .get();
  }

  group('watchDueLotCandidates', () {
    test('納入作用中、有到期日且數量 > 0 的批次；排除數量 0／無到期日／超過 30 天上界', () async {
      final Item milk = await seedItem('過期鮮奶');
      final ItemLot dueLot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14), // 昨天 → 納入。
      );
      final ItemLot emptyLot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 13),
      );
      // 數量歸 0（addLot 不接受非正數）→ 排除。
      await itemRepo.adjustLotQuantity(emptyLot.id, 0);
      await itemRepo.addLot(milk.id, quantity: 2); // 無到期日 → 排除。
      final ItemLot boundaryLot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        // 今天（2026-01-15）+ 30 天：上界邊界 → 納入（歸類仍由分類器
        // 依物品提醒天數決定）。
        expiryDate: DateTime.utc(2026, 2, 14),
      );
      await itemRepo.addLot(
        milk.id,
        quantity: 1,
        // 今天 + 31 天：超出上界 → 排除（remind_days_before 上限 30，
        // 分類器也無法採用）。
        expiryDate: DateTime.utc(2026, 2, 15),
      );
      await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 6, 1), // 遠期 → 排除。
      );

      final List<DueLotCandidate> candidates = await itemRepo
          .watchDueLotCandidates(todayIso: todayIso)
          .first;
      expect(candidates.map((DueLotCandidate c) => c.lot.id).toSet(), <String>{
        dueLot.id,
        boundaryLot.id,
      });
      expect(
        candidates
            .singleWhere((DueLotCandidate c) => c.lot.id == dueLot.id)
            .expiryDate,
        DateTime.utc(2026, 1, 14),
      );
      expect(
        candidates
            .singleWhere((DueLotCandidate c) => c.lot.id == dueLot.id)
            .item
            .name,
        '過期鮮奶',
      );
    });

    test('排除已延後至未來；延後日當天重新納入', () async {
      final Item cheese = await seedItem('起司');
      final ItemLot lot = await itemRepo.addLot(
        cheese.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      final watcher = StreamWatcher<List<DueLotCandidate>>(
        itemRepo.watchDueLotCandidates(todayIso: todayIso),
      );
      addTearDown(watcher.dispose);

      expect(await watcher.next(), hasLength(1));

      // 延後至明天（2026-01-16 > 今天）→ 排除。
      final Future<List<DueLotCandidate>> afterSnooze = watcher.next();
      await itemRepo.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 16));
      expect(await afterSnooze, isEmpty);

      // 延後日改為今天（snooze_until <= todayIso）→ 重新納入。
      final Future<List<DueLotCandidate>> afterSnoozeToday = watcher.next();
      await itemRepo.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 15));
      final List<DueLotCandidate> candidates = await afterSnoozeToday;
      expect(candidates, hasLength(1));
      expect(candidates.single.lot.id, lot.id);
    });

    test('排除軟刪除物品與軟刪除批次', () async {
      final Item milk = await seedItem('鮮奶A');
      final ItemLot kept = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      final ItemLot removed = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 13),
      );
      // 直接標記批次軟刪除（模擬刪除流程）。
      await (db.update(db.itemLots)..where((tbl) => tbl.id.equals(removed.id)))
          .write(const ItemLotsCompanion(deletedAt: Value(1)));

      final Item other = await seedItem('優格B');
      final ItemLot otherLot = await itemRepo.addLot(
        other.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      final watcher = StreamWatcher<List<DueLotCandidate>>(
        itemRepo.watchDueLotCandidates(todayIso: todayIso),
      );
      addTearDown(watcher.dispose);
      expect((await watcher.next()).map((DueLotCandidate c) => c.lot.id), [
        kept.id,
        otherLot.id,
      ]);

      // 軟刪除物品 → 其批次從清單消失，僅剩另一物品的批次。
      final Future<List<DueLotCandidate>> afterDelete = watcher.next();
      await trashRepo.softDeleteItem(milk.id);
      expect((await afterDelete).map((DueLotCandidate c) => c.lot.id), <String>[
        otherLot.id,
      ]);
    });

    test('location_path 來自 items_fts（客廳 / 冰箱）', () async {
      final Item milk = await seedItem('鮮奶');
      await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );

      final List<DueLotCandidate> candidates = await itemRepo
          .watchDueLotCandidates(todayIso: todayIso)
          .first;
      expect(candidates.single.locationPath, '客廳 / 冰箱');
    });

    test(
      '壞到期日候選被排除、stream 正常發值，並經 FlutterError.reportError 上報（library: iso_date）',
      () async {
        final Item milk = await seedItem('壞日期鮮奶');
        final ItemLot good = await itemRepo.addLot(
          milk.id,
          quantity: 1,
          expiryDate: DateTime.utc(2026, 1, 14),
        );
        // 直接以 SQL 值寫入壞到期日（繞過 formatIsoDate 的寫入路徑，
        // 模擬外部匯入／歷史壞資料）。年份取 2020：30 天上界以
        // `'YYYY-MM-DD'` 字串比較過濾，'2026-13-99' 會先被上界排除而
        // 進不到解析器；'2020-13-99'（無曆法日期：13 月）可通過上界，
        // 同樣驗證「壞值 → 排除＋上報」的路徑。
        await db
            .into(db.itemLots)
            .insert(
              ItemLotsCompanion.insert(
                id: 'bad-expiry-lot',
                itemId: milk.id,
                expiryDate: const Value('2020-13-99'),
                updatedAt: t0.millisecondsSinceEpoch,
              ),
            );

        final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
        final FlutterExceptionHandler? original = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {
          reported.add(details);
        };
        addTearDown(() => FlutterError.onError = original);

        final watcher = StreamWatcher<List<DueLotCandidate>>(
          itemRepo.watchDueLotCandidates(todayIso: todayIso),
        );
        addTearDown(watcher.dispose);

        // stream 正常發值（資料事件、非錯誤事件），僅含日期合法的批次。
        final List<DueLotCandidate> candidates = await watcher.next();
        expect(candidates.map((DueLotCandidate c) => c.lot.id), <String>[
          good.id,
        ]);

        // 壞值經 tryParseIsoDateLenient 上報（非靜默）。
        expect(reported, isNotEmpty);
        expect(
          reported.every(
            (FlutterErrorDetails details) => details.library == 'iso_date',
          ),
          isTrue,
        );
        expect(reported.first.exception, isA<FormatException>());
      },
    );

    test('snooze／consume／adjust 後發出新值', () async {
      final Item milk = await seedItem('鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      final watcher = StreamWatcher<List<DueLotCandidate>>(
        itemRepo.watchDueLotCandidates(todayIso: todayIso),
      );
      addTearDown(watcher.dispose);
      expect(await watcher.next(), hasLength(1));

      // 用完（數量歸 0）→ 排除。
      final Future<List<DueLotCandidate>> afterConsume = watcher.next();
      await itemRepo.markLotConsumed(lot.id);
      expect(await afterConsume, isEmpty);

      // 調整回 2 件 → 重新納入。
      final Future<List<DueLotCandidate>> afterAdjust = watcher.next();
      await itemRepo.adjustLotQuantity(lot.id, 2);
      expect(await afterAdjust, hasLength(1));

      // 延後至明天 → 排除；清除延後 → 重新納入。
      final Future<List<DueLotCandidate>> afterSnooze = watcher.next();
      await itemRepo.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 16));
      expect(await afterSnooze, isEmpty);
      final Future<List<DueLotCandidate>> afterClear = watcher.next();
      await itemRepo.clearSnooze(lot.id);
      expect(await afterClear, hasLength(1));
    });
  });

  group('snoozeLotUntil', () {
    test('設定 snooze_until 與 UPDATE log（note snooze_until=<ISO>）', () async {
      final Item milk = await seedItem('鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );

      await itemRepo.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 16));

      final ItemLot row = (await itemRepo.getLot(lot.id))!;
      expect(row.snoozeUntil, '2026-01-16');
      final List<InventoryLog> updates = (await logsOf(milk.id))
          .where((InventoryLog log) => log.actionType == 'UPDATE')
          .toList();
      expect(updates, isNotEmpty);
      expect(updates.last.lotId, lot.id);
      expect(updates.last.note, 'snooze_until=2026-01-16');
    });

    test('批次不存在 → EntityNotFoundException 且資料庫不變', () async {
      final Item milk = await seedItem('鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      final int logsBefore = (await logsOf(milk.id)).length;

      await expectLater(
        itemRepo.snoozeLotUntil('nonexistent-lot', DateTime.utc(2026, 1, 16)),
        throwsA(isA<EntityNotFoundException>()),
      );

      final ItemLot row = (await itemRepo.getLot(lot.id))!;
      expect(row.snoozeUntil, isNull);
      expect((await logsOf(milk.id)).length, logsBefore);
    });

    test('已軟刪除批次 → EntityNotFoundException 且資料庫不變', () async {
      final Item milk = await seedItem('鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      await (db.update(db.itemLots)..where((tbl) => tbl.id.equals(lot.id)))
          .write(const ItemLotsCompanion(deletedAt: Value(1)));
      final int logsBefore = (await logsOf(milk.id)).length;

      await expectLater(
        itemRepo.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 16)),
        throwsA(isA<EntityNotFoundException>()),
      );
      final List<InventoryLog> logs = await logsOf(milk.id);
      expect(logs.length, logsBefore);
      // 軟刪除標記未被移除。
      final ItemLot row = await (db.select(
        db.itemLots,
      )..where((tbl) => tbl.id.equals(lot.id))).getSingle();
      expect(row.deletedAt, isNotNull);
      expect(row.snoozeUntil, isNull);
    });
  });

  group('clearSnooze', () {
    test('清除 snooze_until 為 NULL 並寫 UPDATE log（note clear_snooze）', () async {
      final Item milk = await seedItem('鮮奶');
      final ItemLot lot = await itemRepo.addLot(
        milk.id,
        quantity: 1,
        expiryDate: DateTime.utc(2026, 1, 14),
      );
      await itemRepo.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 16));

      await itemRepo.clearSnooze(lot.id);

      final ItemLot row = (await itemRepo.getLot(lot.id))!;
      expect(row.snoozeUntil, isNull);
      final List<InventoryLog> updates = (await logsOf(milk.id))
          .where((InventoryLog log) => log.actionType == 'UPDATE')
          .toList();
      expect(updates.last.lotId, lot.id);
      expect(updates.last.note, 'clear_snooze');
    });

    test('批次不存在 → EntityNotFoundException 且不寫 log', () async {
      final Item milk = await seedItem('鮮奶');
      final int logsBefore = (await logsOf(milk.id)).length;

      await expectLater(
        itemRepo.clearSnooze('nonexistent-lot'),
        throwsA(isA<EntityNotFoundException>()),
      );
      expect((await logsOf(milk.id)).length, logsBefore);
    });
  });

  group('watchLowStockItems', () {
    test('min_quantity 為 null 排除；總量等於門檻納入', () async {
      final Item eggs = await seedItem('雞蛋', minQuantity: 3);
      await itemRepo.addLot(eggs.id, quantity: 2); // 無到期日，總量 2 ≤ 3。
      final Item salt = await seedItem('鹽巴'); // 無門檻 → 排除。
      await itemRepo.addLot(salt.id, quantity: 1);
      final Item enough = await seedItem('米', minQuantity: 3);
      await itemRepo.addLot(enough.id, quantity: 3); // 總量 3 == 門檻 → 納入。

      final List<LowStockItem> lowStock = await itemRepo
          .watchLowStockItems()
          .first;
      expect(lowStock.map((LowStockItem e) => e.item.name), <String>[
        '米',
        '雞蛋',
      ]); // name 升冪：米 (U+7C73) 在雞 (U+96DE) 前。
      final LowStockItem eggsEntry = lowStock.singleWhere(
        (LowStockItem e) => e.item.id == eggs.id,
      );
      expect(eggsEntry.totalQuantity, 2);
      expect(eggsEntry.minQuantity, 3);
      expect(eggsEntry.locationPath, '客廳 / 冰箱');
    });

    test('補貨超過門檻後移除；扣減後重新納入', () async {
      final Item eggs = await seedItem('雞蛋', minQuantity: 3);
      final ItemLot lot = await itemRepo.addLot(eggs.id, quantity: 2);
      final watcher = StreamWatcher<List<LowStockItem>>(
        itemRepo.watchLowStockItems(),
      );
      addTearDown(watcher.dispose);
      expect(await watcher.next(), hasLength(1));

      // 補貨 2 → 總量 4 > 3 → 移除。
      final Future<List<LowStockItem>> afterRestock = watcher.next();
      await itemRepo.addLot(eggs.id, quantity: 2);
      expect(await afterRestock, isEmpty);

      // 用完補貨批次 → 總量 2 ≤ 3 → 重新納入。
      final Future<List<LowStockItem>> afterConsume = watcher.next();
      await itemRepo.markLotConsumed(lot.id);
      expect(await afterConsume, hasLength(1));
    });
  });
}
