import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/presentation/item_detail_page.dart';
import 'package:my_home_inventory/features/search/presentation/search_page.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/mutable_clock.dart';
import '../../../helpers/pump_app.dart'
    show disposeTreeBeforeClose, kPumpAppDefaultTime, pumpApp;
import '../../../helpers/test_database.dart';

/// 首頁（今日動態，P2-4）Widget 測試：三區段標題與計數、左滑用完
/// （僅扣該批次＋Undo）、右滑明天再提醒（＋Undo）、低庫存卡、搜尋列
/// 入口、整體空狀態與「明天」時鐘下已延後批次重新出現。
///
/// 「今天」固定為 2026-01-15（kPumpAppDefaultTime）；延後一天為
/// 2026-01-16。
typedef SeededHome = ({
  Node space,
  Node fridge,
  Item milk,
  ItemLot milkExpired, // L1：已過期（2026-01-14）、數量 1。
  ItemLot milkFresh, // L2：未到期（2026-12-31）、數量 2。
  Item yogurt,
  ItemLot yogurtLot, // 快到期（2026-01-18，預設門檻 3 天）。
  Item eggs,
  ItemLot eggsLot, // 低庫存（門檻 3、總量 2、無到期日）。
});

void main() {
  /// 種子資料（依參數決定是否建立快到期／低庫存物品，讓滑動測試的
  /// 卡片留在視窗可視範圍內）。
  Future<SeededHome> seedHome(
    AppDatabase db, {
    bool withYogurt = true,
    bool withEggs = true,
  }) async {
    final FixedClock clock = FixedClock(kPumpAppDefaultTime);
    final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Node fridge = await nodes.createContainer(
      space.id,
      '冰箱',
      TemplateType.custom,
    );
    final DriftItemRepository items = DriftItemRepository(db, clock: clock);
    final Item milk = await items.createItem(nodeId: fridge.id, name: '過期鮮奶');
    final ItemLot milkExpired = await items.addLot(
      milk.id,
      quantity: 1,
      expiryDate: DateTime.utc(2026, 1, 14), // 昨天。
    );
    final ItemLot milkFresh = await items.addLot(
      milk.id,
      quantity: 2,
      expiryDate: DateTime.utc(2026, 12, 31), // 遠期。
    );
    final Item yogurt = await items.createItem(nodeId: fridge.id, name: '優格');
    final ItemLot yogurtLot = await items.addLot(
      yogurt.id,
      quantity: 5,
      expiryDate: DateTime.utc(2026, 1, 18), // 今天 + 3。
    );
    final Item eggs = await items.createItem(
      nodeId: fridge.id,
      name: '雞蛋',
      minQuantity: 3,
    );
    final ItemLot eggsLot = await items.addLot(eggs.id, quantity: 2);
    return (
      space: space,
      fridge: fridge,
      milk: milk,
      milkExpired: milkExpired,
      milkFresh: milkFresh,
      yogurt: yogurt,
      yogurtLot: yogurtLot,
      eggs: eggs,
      eggsLot: eggsLot,
    );
  }

  Future<List<InventoryLog>> logsOf(AppDatabase db, String itemId) {
    return (db.select(db.inventoryLogs)
          ..where((tbl) => tbl.itemId.equals(itemId))
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.createdAt),
            (tbl) => OrderingTerm.asc(tbl.rowId),
          ]))
        .get();
  }

  /// 讓 SnackBar 的 5 秒 timer 在測試結束前觸發並播完動畫。
  Future<void> flushSnackBarTimer(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  testWidgets('三區段標題與計數；過期卡顯示「已過期」徽章、快到期卡顯示「N 天後到期」、低庫存卡顯示「剩 X / 低於 Y」', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededHome seeded = await seedHome(db);
    await pumpApp(tester, db: db);

    // 放大測試表面，讓三個區段全部進入可視範圍（ListView 為 lazy）。
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();

    // 區段標題與計數。
    expect(find.text('已過期 (1)'), findsOneWidget);
    expect(find.text('快到期 (1)'), findsOneWidget);
    expect(find.text('低庫存 (1)'), findsOneWidget);

    // 過期卡：物品名稱＋「已過期」徽章；數量與位置。
    expect(
      find.byKey(Key('due_card_${seeded.milkExpired.id}')),
      findsOneWidget,
    );
    expect(find.text('過期鮮奶'), findsOneWidget);
    expect(find.text('已過期'), findsOneWidget);
    expect(find.text('數量 1 件'), findsOneWidget);
    // 兩張待辦卡與低庫存卡都在「客廳 / 冰箱」。
    expect(find.text('客廳 / 冰箱'), findsNWidgets(3));

    // 快到期卡：「3 天後到期」徽章（未到期批次不出現為待辦卡）。
    expect(find.byKey(Key('due_card_${seeded.yogurtLot.id}')), findsOneWidget);
    expect(find.text('優格'), findsOneWidget);
    expect(find.text('3 天後到期'), findsOneWidget);
    expect(
      find.byKey(Key('due_card_${seeded.milkFresh.id}')),
      findsNothing,
      reason: '未進入提醒範圍的批次不應出現在待辦區',
    );

    // 低庫存卡：「剩 2 / 低於 3」。
    expect(find.byKey(Key('low_stock_card_${seeded.eggs.id}')), findsOneWidget);
    expect(find.text('雞蛋'), findsOneWidget);
    expect(find.text('剩 2 / 低於 3'), findsOneWidget);
  });

  testWidgets(
    '左滑「用完」僅扣該批次：L1 歸 0、L2 不變、CONSUME log；Undo 後 L1 還原、卡片重現、ADJUST log（note undo）',
    (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final SeededHome seeded = await seedHome(
        db,
        withYogurt: false,
        withEggs: false,
      );
      final DriftItemRepository items = DriftItemRepository(db);
      await pumpApp(tester, db: db);
      expect(
        find.byKey(Key('due_card_${seeded.milkExpired.id}')),
        findsOneWidget,
      );

      // 對 L1 卡片左滑 → 點「用完」。
      await tester.drag(
        find.byKey(Key('due_card_${seeded.milkExpired.id}')),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(Key('due_card_consume_${seeded.milkExpired.id}')),
      );
      await tester.pumpAndSettle();

      // DB：L1 = 0、L2 仍為 2（僅扣該批次，TC-LOT-01）。
      expect((await items.getLot(seeded.milkExpired.id))!.quantity, 0);
      expect((await items.getLot(seeded.milkFresh.id))!.quantity, 2);
      // L1 有 CONSUME log（delta −1、附 lot_id）。
      final List<InventoryLog> consumeLogs = (await logsOf(
        db,
        seeded.milk.id,
      )).where((InventoryLog log) => log.actionType == 'CONSUME').toList();
      expect(consumeLogs, hasLength(1));
      expect(consumeLogs.single.lotId, seeded.milkExpired.id);
      expect(consumeLogs.single.quantityDelta, -1);
      // 卡片消失。
      expect(
        find.byKey(Key('due_card_${seeded.milkExpired.id}')),
        findsNothing,
      );

      // 點 SnackBar「復原」→ L1 回到 1、卡片重新出現、ADJUST log（note undo）。
      await tester.tap(find.byKey(const Key('undo_action')));
      await tester.pumpAndSettle();
      expect((await items.getLot(seeded.milkExpired.id))!.quantity, 1);
      expect(
        find.byKey(Key('due_card_${seeded.milkExpired.id}')),
        findsOneWidget,
      );
      final List<InventoryLog> undoLogs = (await logsOf(db, seeded.milk.id))
          .where((InventoryLog log) {
            return log.actionType == 'ADJUST' && log.note == 'undo';
          })
          .toList();
      expect(undoLogs, hasLength(1));
      expect(undoLogs.single.lotId, seeded.milkExpired.id);
      expect(undoLogs.single.quantityDelta, 1);

      await flushSnackBarTimer(tester);
    },
  );

  testWidgets('右滑「明天再提醒」：snooze_until 為明天、UPDATE log；「復原」後清為 null、卡片重現', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededHome seeded = await seedHome(db, withEggs: false);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);

    // 對快到期卡右滑 → 點「明天再提醒」。
    await tester.drag(
      find.byKey(Key('due_card_${seeded.yogurtLot.id}')),
      const Offset(500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('due_card_snooze_${seeded.yogurtLot.id}')));
    await tester.pumpAndSettle();

    // snooze_until 等於明天（2026-01-15 + 1 天，固定時鐘）＋ UPDATE log。
    final ItemLot snoozed = (await items.getLot(seeded.yogurtLot.id))!;
    expect(snoozed.snoozeUntil, '2026-01-16');
    final List<InventoryLog> updates = (await logsOf(
      db,
      seeded.yogurt.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').toList();
    expect(updates.last.note, 'snooze_until=2026-01-16');
    // 卡片消失（已延後 → 查詢排除）。
    expect(find.byKey(Key('due_card_${seeded.yogurtLot.id}')), findsNothing);

    // 點「復原」→ snooze_until 為 null、卡片重新出現。
    await tester.tap(find.byKey(const Key('snooze_undo_action')));
    await tester.pumpAndSettle();
    final ItemLot restored = (await items.getLot(seeded.yogurtLot.id))!;
    expect(restored.snoozeUntil, isNull);
    expect(find.byKey(Key('due_card_${seeded.yogurtLot.id}')), findsOneWidget);
    final List<InventoryLog> updatesAfterUndo = (await logsOf(
      db,
      seeded.yogurt.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').toList();
    expect(updatesAfterUndo.last.note, 'clear_snooze');

    await flushSnackBarTimer(tester);
  });

  testWidgets('低庫存卡點擊導向物品詳情；補貨超過門檻後卡片消失', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededHome seeded = await seedHome(db, withYogurt: false);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);

    // 點低庫存卡 → /items/<id>。
    await tester.tap(find.byKey(Key('low_stock_card_${seeded.eggs.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(ItemDetailPage), findsOneWidget);
    expect(
      tester.widget<ItemDetailPage>(find.byType(ItemDetailPage)).itemId,
      seeded.eggs.id,
    );

    // 返回首頁。
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);

    // 補貨 2 件 → 總量 4 > 門檻 3 → 卡片消失。
    await items.addLot(seeded.eggs.id, quantity: 2);
    await tester.pumpAndSettle();
    expect(find.byKey(Key('low_stock_card_${seeded.eggs.id}')), findsNothing);
    expect(find.text('低庫存 (0)'), findsOneWidget);
    expect(find.text('庫存充足'), findsOneWidget);
  });

  testWidgets('搜尋列點擊 → 導向 /search', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await seedHome(db);
    await pumpApp(tester, db: db);

    await tester.tap(find.byKey(const Key('home_search_bar')));
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);
  });

  testWidgets('全部為空 → 整體空狀態文案（不顯示三區段）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    expect(find.byKey(const Key('home_search_bar')), findsOneWidget);
    expect(find.byKey(const Key('home_empty_state')), findsOneWidget);
    expect(find.text('目前沒有待辦事項'), findsOneWidget);
    expect(find.byKey(const Key('home_section_expired')), findsNothing);
    expect(find.byKey(const Key('home_section_expiring')), findsNothing);
    expect(find.byKey(const Key('home_section_low_stock')), findsNothing);
  });

  testWidgets('以「明天」的 FixedClock 重新 pumpApp → 昨天延後的批次重新出現在過期區', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final FixedClock clock = FixedClock(kPumpAppDefaultTime);
    final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final DriftItemRepository items = DriftItemRepository(db, clock: clock);
    final Item cheese = await items.createItem(nodeId: space.id, name: '起司');
    final ItemLot lot = await items.addLot(
      cheese.id,
      quantity: 1,
      expiryDate: DateTime.utc(2026, 1, 14),
    );
    // 昨天（2026-01-15 當天）把批次延後至「明天」2026-01-16。
    await items.snoozeLotUntil(lot.id, DateTime.utc(2026, 1, 16));

    // 今天（2026-01-15）：延後中 → 卡片不出現（此時待辦全空，顯示
    // 整體空狀態）。
    await pumpApp(tester, db: db, clock: clock);
    expect(find.byKey(Key('due_card_${lot.id}')), findsNothing);
    expect(find.byKey(const Key('home_empty_state')), findsOneWidget);

    // 以「明天」的 FixedClock 重新 pumpApp：延後日已到期 → 重新納入（過期區）。
    await pumpApp(
      tester,
      db: db,
      clock: FixedClock(DateTime.utc(2026, 1, 16, 8, 30)),
    );
    expect(find.byKey(Key('due_card_${lot.id}')), findsOneWidget);
    expect(find.text('已過期 (1)'), findsOneWidget);
    expect(find.text('已過期'), findsOneWidget);
  });

  testWidgets('C1 回前景重算今天：日期前進後卡片重新分類，延後寫入新「明天」', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    // 種子以固定時鐘建立；App 端注入可變時鐘，模擬 App 存活期間跨午夜。
    final DriftNodeRepository nodes = DriftNodeRepository(
      db,
      clock: FixedClock(kPumpAppDefaultTime),
    );
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final DriftItemRepository items = DriftItemRepository(
      db,
      clock: FixedClock(kPumpAppDefaultTime),
    );
    final Item milk = await items.createItem(nodeId: space.id, name: '牛奶');
    final ItemLot lot = await items.addLot(
      milk.id,
      quantity: 1,
      expiryDate: DateTime.utc(2026, 1, 15), // 今天到期。
    );

    final MutableClock clock = MutableClock(DateTime.utc(2026, 1, 15, 8, 30));
    await pumpApp(tester, db: db, clock: clock);

    // 今天（2026-01-15）：快到期、「今天到期」徽章。
    expect(find.byKey(Key('due_card_${lot.id}')), findsOneWidget);
    expect(find.text('快到期 (1)'), findsOneWidget);
    expect(find.text('已過期 (0)'), findsOneWidget);
    expect(find.text('今天到期'), findsOneWidget);

    // 跨午夜：時鐘推進到 2026-01-16，模擬退至背景（inactive）後回前景
    // （resumed）→ App 層 invalidate(todayProvider)。
    clock.advanceTo(DateTime.utc(2026, 1, 16, 8, 30));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    // 卡片重新分類：同一張卡現在落在已過期區。
    expect(find.byKey(Key('due_card_${lot.id}')), findsOneWidget);
    expect(find.text('已過期 (1)'), findsOneWidget);
    expect(find.text('快到期 (0)'), findsOneWidget);
    expect(find.text('沒有即將到期的物品'), findsOneWidget);
    expect(find.text('今天到期'), findsNothing);

    // 此時右滑「明天再提醒」→ snooze_until 以新「今天」推算 = 2026-01-17。
    await tester.drag(
      find.byKey(Key('due_card_${lot.id}')),
      const Offset(500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('due_card_snooze_${lot.id}')));
    await tester.pumpAndSettle();
    final ItemLot snoozed = (await items.getLot(lot.id))!;
    expect(snoozed.snoozeUntil, '2026-01-17');
    final List<InventoryLog> updates = (await logsOf(
      db,
      milk.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').toList();
    expect(updates.last.note, 'snooze_until=2026-01-17');
    // 延後至明天 → 查詢排除、卡片消失。
    expect(find.byKey(Key('due_card_${lot.id}')), findsNothing);

    await flushSnackBarTimer(tester);
  });

  testWidgets('同時僅一張待辦卡展開：展開 A 後展開 B → A 自動收合', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededHome seeded = await seedHome(db, withEggs: false);
    await pumpApp(tester, db: db);

    // 展開 A（過期卡，左滑）→「用完」動作鈕出現。
    await tester.drag(
      find.byKey(Key('due_card_${seeded.milkExpired.id}')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('due_card_consume_${seeded.milkExpired.id}')),
      findsOneWidget,
    );

    // 展開 B（快到期卡，右滑）→ 同組互斥：A 自動收合。
    await tester.drag(
      find.byKey(Key('due_card_${seeded.yogurtLot.id}')),
      const Offset(500, 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(Key('due_card_snooze_${seeded.yogurtLot.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('due_card_consume_${seeded.milkExpired.id}')),
      findsNothing,
    );
  });
}
