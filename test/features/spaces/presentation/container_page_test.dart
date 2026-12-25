import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/app/router.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/items/application/quick_quantity_provider.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/presentation/item_detail_page.dart';
import 'package:my_home_inventory/features/items/presentation/item_grid_view.dart';
import 'package:my_home_inventory/features/items/presentation/item_list_view.dart';
import 'package:my_home_inventory/features/items/presentation/item_tile.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/spaces/presentation/container_page.dart';
import 'package:my_home_inventory/features/spaces/presentation/spaces_page.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../../helpers/pump_app.dart' show disposeTreeBeforeClose, pumpApp;
import '../../../helpers/test_database.dart';
import 'container_page_test_support.dart';

/// 容器內容頁（P2-2）Widget 測試：麵包屑、子容器、視圖切換與偏好持久化、
/// 排序、快速加減（FEFO）＋Undo、無批次引導、批次展開與「用完」、
/// 新增物品／容器、容器選單（改名／搬移／刪除、空間不含搬移）、物品導航。
void main() {
  testWidgets('麵包屑顯示「根空間 › 容器」，點根空間導向該空間的容器頁', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    // 麵包屑：客廳 › 置物櫃（根在前、目前節點為最後一段）。
    expect(find.byKey(const Key('breadcrumb_bar')), findsOneWidget);
    expect(find.byKey(Key('breadcrumb_${seeded.space.id}')), findsOneWidget);
    expect(find.byKey(Key('breadcrumb_${seeded.box.id}')), findsOneWidget);
    expect(find.text('客廳'), findsOneWidget);
    // 目前節點在 AppBar 標題與麵包屑各出現一次。
    expect(find.text('置物櫃'), findsNWidgets(2));

    // 點根空間 → context.go 到該空間的容器頁。
    await tester.tap(find.byKey(Key('breadcrumb_${seeded.space.id}')));
    await tester.pumpAndSettle();

    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      seeded.space.id,
    );
    final Text title = tester.widget<Text>(
      find.byKey(const Key('container_page_title')),
    );
    expect(title.data, '客廳');
  });

  testWidgets('子容器列出於「容器」區，點擊導向 /spaces/<childId>', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededNesting seeded = await seedNestedContainers(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);

    // 容器區列出子容器 置物櫃。
    expect(find.byKey(Key('container_chip_${seeded.box.id}')), findsOneWidget);
    expect(find.text('置物櫃'), findsOneWidget);

    // 點擊 → 進入子容器頁，麵包屑三層。
    await tester.tap(find.byKey(Key('container_chip_${seeded.box.id}')));
    await tester.pumpAndSettle();

    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      seeded.box.id,
    );
    // 麵包屑為「客廳 › 置物櫃」（祖先由根到目前）。
    expect(find.byKey(Key('breadcrumb_${seeded.space.id}')), findsOneWidget);
    expect(find.byKey(Key('breadcrumb_${seeded.box.id}')), findsOneWidget);
    // 子孫（內盒）不出現在麵包屑，而是列於容器區。
    expect(find.byKey(Key('breadcrumb_${seeded.inner.id}')), findsNothing);
    expect(
      find.byKey(Key('container_chip_${seeded.inner.id}')),
      findsOneWidget,
    );
  });

  testWidgets('視圖切換：預設條列 → 切網格；偏好持久化（重新 pump 仍為網格）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);

    // 第一階段：預設條列。
    await pumpApp(tester, db: db, preferences: <String, Object>{});
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    expect(find.byType(ItemListView), findsOneWidget);
    expect(find.byType(ItemGridView), findsNothing);

    // 切換為網格 → 立即生效，且寫入偏好。
    await tester.tap(find.byKey(const Key('view_mode_toggle')));
    await tester.pumpAndSettle();
    expect(find.byType(ItemGridView), findsOneWidget);
    expect(find.byType(ItemListView), findsNothing);

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings.view_mode'), 'grid');

    // 第二階段：模擬重啟（同一組偏好重新 pumpApp）→ 仍為網格。
    await disposeTreeBeforeClose(tester);
    await pumpApp(
      tester,
      db: db,
      preferences: <String, Object>{'settings.view_mode': 'grid'},
    );
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);
    expect(find.byType(ItemGridView), findsOneWidget);
    expect(find.byType(ItemListView), findsNothing);
  });

  testWidgets('排序選單：名稱／到期日／數量改變列表順序', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final DriftNodeRepository nodes = DriftNodeRepository(db);
    final DriftItemRepository items = DriftItemRepository(db);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Node box = await nodes.createContainer(
      space.id,
      '置物櫃',
      TemplateType.custom,
    );
    // 名稱碼序：蘋果(U+860B) > 櫻桃(U+6afb)；qty：水壺 9 > 蘋果 1 > 櫻桃 0。
    final Item apple = await items.createItem(nodeId: box.id, name: '蘋果');
    final Item cherry = await items.createItem(nodeId: box.id, name: '櫻桃');
    final Item flask = await items.createItem(nodeId: box.id, name: '水壺');
    await items.addLot(
      apple.id,
      quantity: 1,
      expiryDate: DateTime.utc(2026, 6, 1),
    );
    final ItemLot cherryLot = await items.addLot(
      cherry.id,
      quantity: 1,
      expiryDate: DateTime.utc(2026, 3, 1),
    );
    await items.adjustLotQuantity(cherryLot.id, 0); // 已用完
    await items.addLot(
      flask.id,
      quantity: 9,
      expiryDate: DateTime.utc(2026, 9, 1),
    );

    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, space);
    await openContainerPage(tester, box);

    // 預設（名稱）：櫻桃 → 水壺 → 蘋果（碼序 U+6afb < U+6c34 < U+860b）。
    await tester.tap(find.byKey(const Key('sort_menu_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sort_option_name')));
    await tester.pumpAndSettle();
    expect(
      itemIdsInOrder(tester),
      orderedEquals(<String>[cherry.id, flask.id, apple.id]),
    );

    // 到期日：蘋果(6/1) → 水壺(9/1) → 櫻桃最後（其唯一批次已用完，
    // earliestExpiry 僅計 quantity > 0 的批次 → 視為無到期日）。
    await tester.tap(find.byKey(const Key('sort_menu_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sort_option_expiry')));
    await tester.pumpAndSettle();
    expect(
      itemIdsInOrder(tester),
      orderedEquals(<String>[apple.id, flask.id, cherry.id]),
    );

    // 數量：水壺 9 → 蘋果 1 → 櫻桃 0。
    await tester.tap(find.byKey(const Key('sort_menu_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sort_option_quantity')));
    await tester.pumpAndSettle();
    expect(
      itemIdsInOrder(tester),
      orderedEquals(<String>[flask.id, apple.id, cherry.id]),
    );
  });

  testWidgets('條列快速 −：FEFO 扣最早批次；Undo 還原並寫 undo 紀錄', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(Key('quick_minus_${seeded.milk.id}')));
    await tester.pumpAndSettle();

    // L1（快到期）被扣 1：2 → 1；L2 不變。
    final List<ItemLot> lotsAfter = await items.activeLots(seeded.milk.id);
    expect(
      lotsAfter.map((ItemLot lot) => lot.id),
      orderedEquals(<String>[seeded.milkL1.id, seeded.milkL2.id]),
    );
    expect(lotsAfter[0].quantity, 1);
    expect(lotsAfter[1].quantity, 3);
    List<InventoryLog> logs = await _logsFor(db, seeded.milk.id);
    expect(logs.last.actionType, 'CONSUME');
    expect(logs.last.lotId, seeded.milkL1.id);
    expect(logs.last.quantityDelta, -1);

    // 按 Undo → L1 回 2，寫入 note=undo 的 ADJUST。
    await tester.tap(find.byKey(const Key('undo_action')));
    await tester.pumpAndSettle();

    final List<ItemLot> lotsUndone = await items.activeLots(seeded.milk.id);
    expect(lotsUndone[0].quantity, 2);
    expect(lotsUndone[1].quantity, 3);
    logs = await _logsFor(db, seeded.milk.id);
    expect(logs.last.actionType, 'ADJUST');
    expect(logs.last.note, 'undo');
    expect(logs.last.quantityDelta, 1);

    await flushSnackBarTimer(tester);
  });

  testWidgets('Undo SnackBar 持續 5 秒（M2）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(Key('quick_minus_${seeded.milk.id}')));
    await tester.pumpAndSettle();

    final SnackBar bar = tester.widget<SnackBar>(
      find.byKey(const Key('undo_snackbar')),
    );
    expect(bar.duration, const Duration(seconds: 5));

    await flushSnackBarTimer(tester);
  });

  testWidgets('快速 ＋：加到最晚到期批次；Undo 還原', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(Key('quick_plus_${seeded.milk.id}')));
    await tester.pumpAndSettle();

    // L1（快到期）不變；L2（最晚到期）加 1：3 → 4。
    final List<ItemLot> lotsAfter = await items.activeLots(seeded.milk.id);
    expect(lotsAfter[0].quantity, 2);
    expect(lotsAfter[1].quantity, 4);
    final List<InventoryLog> logsAfter = await _logsFor(db, seeded.milk.id);
    expect(logsAfter.last.actionType, 'RESTOCK');
    expect(logsAfter.last.lotId, seeded.milkL2.id);
    expect(logsAfter.last.quantityDelta, 1);

    // Undo → L2 回 3。
    await tester.tap(find.byKey(const Key('undo_action')));
    await tester.pumpAndSettle();
    final List<ItemLot> lotsUndone = await items.activeLots(seeded.milk.id);
    expect(lotsUndone[1].quantity, 3);
    final List<InventoryLog> logsUndone = await _logsFor(db, seeded.milk.id);
    expect(logsUndone.last.actionType, 'ADJUST');
    expect(logsUndone.last.note, 'undo');

    await flushSnackBarTimer(tester);
  });

  testWidgets('無批次物品：− 顯示「尚無批次」SnackBar，「新增批次」可開表單且驗證數量（m2/m5）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    // m2：無批次 → NoLotAvailableException 經 reportError 上報，測試環境
    // 視未預期錯誤為失敗，先安裝收集器。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await tester.tap(find.byKey(Key('quick_minus_${seeded.cookie.id}')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('no_lot_snackbar')), findsOneWidget);
    expect(find.text('尚無批次'), findsOneWidget);
    expect(find.text('新增批次'), findsOneWidget);
    // m2：錯誤已上報且不靜默（library: quick_quantity）。
    expect(reported, hasLength(1));
    expect(reported.single.library, 'quick_quantity');

    // 點「新增批次」→ 新增批次表單出現。
    await tester.tap(find.byKey(const Key('no_lot_add_lot_action')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_lot_sheet')), findsOneWidget);

    // m5：錯誤路徑——0、負數、NaN、Infinity 皆顯示錯誤且不建立。
    final DriftItemRepository items = DriftItemRepository(db);
    for (final String bad in <String>['0', '-1', 'NaN', 'Infinity', 'abc']) {
      await tester.enterText(
        find.byKey(const Key('add_lot_quantity_field')),
        bad,
      );
      await tester.tap(find.byKey(const Key('add_lot_submit')));
      await tester.pumpAndSettle();
      expect(find.text('數量須為正數'), findsOneWidget, reason: '輸入「$bad」應顯示錯誤');
      expect(
        find.byKey(const Key('add_lot_sheet')),
        findsOneWidget,
        reason: '輸入「$bad」時表單不關閉',
      );
    }
    expect(await items.activeLots(seeded.cookie.id), isEmpty);

    // 合法輸入 → 建立批次並關閉表單。
    await tester.enterText(
      find.byKey(const Key('add_lot_quantity_field')),
      '2',
    );
    await tester.tap(find.byKey(const Key('add_lot_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_lot_sheet')), findsNothing);
    final List<ItemLot> cookieLots = await items.activeLots(seeded.cookie.id);
    expect(cookieLots, hasLength(1));
    expect(cookieLots.single.quantity, 2);

    await flushSnackBarTimer(tester);
  });

  testWidgets('批次僅 0.5 件：快速 − 顯示「批次剩餘數量不足」（m2 分流）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final DriftNodeRepository nodes = DriftNodeRepository(db);
    final DriftItemRepository items = DriftItemRepository(db);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Node box = await nodes.createContainer(
      space.id,
      '置物櫃',
      TemplateType.custom,
    );
    final Item sauce = await items.createItem(nodeId: box.id, name: '醬料');
    final ItemLot sauceLot = await items.addLot(
      sauce.id,
      quantity: 0.5,
      expiryDate: DateTime.utc(2026, 6, 1),
    );

    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, space);
    await openContainerPage(tester, box);

    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await tester.tap(find.byKey(Key('quick_minus_${sauce.id}')));
    await tester.pumpAndSettle();

    // m2：批次存在但數量不足 → 與「尚無批次」分流為「批次剩餘數量不足」。
    expect(find.text('批次剩餘數量不足'), findsOneWidget);
    expect(find.text('尚無批次'), findsNothing);
    expect(reported, hasLength(1));
    expect(reported.single.library, 'quick_quantity');

    // 批次數量不變（0.5），扣減失敗不寫 log。
    final ItemLot after = await items
        .getLot(sauceLot.id)
        .then((ItemLot? l) => l!);
    expect(after.quantity, 0.5);

    await flushSnackBarTimer(tester);
  });

  testWidgets('展開批次：顯示數量與到期徽章；「用完」僅清目標批次且可 Undo', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    // 展開鮮奶列。
    await tester.tap(find.byKey(Key('item_row_${seeded.milk.id}')));
    await tester.pumpAndSettle();

    // 批次數量與徽章：L1 快到期（今天+3 天 →「3 天後到期」）、L2「有效」。
    // 列頭徽章（物品最早到期 = L1）與 L1 批次徽章同為「3 天後到期」。
    expect(find.byKey(Key('lot_quantity_${seeded.milkL1.id}')), findsOneWidget);
    expect(find.text('2 件'), findsOneWidget);
    expect(find.text('3 天後到期'), findsNWidgets(2));
    expect(find.text('3 件'), findsOneWidget);
    expect(find.text('有效'), findsOneWidget);

    // L1「用完」→ L1 歸 0、L2 不變；Undo 還原。
    await tester.tap(find.byKey(Key('lot_consume_all_${seeded.milkL1.id}')));
    await tester.pumpAndSettle();

    final List<ItemLot> lotsAfter = await items.activeLots(seeded.milk.id);
    expect(lotsAfter[0].quantity, 0);
    expect(lotsAfter[1].quantity, 3);

    await tester.tap(find.byKey(const Key('undo_action')));
    await tester.pumpAndSettle();
    final List<ItemLot> lotsUndone = await items.activeLots(seeded.milk.id);
    expect(lotsUndone[0].quantity, 2);
    expect(lotsUndone[1].quantity, 3);
    final List<InventoryLog> logs = await _logsFor(db, seeded.milk.id);
    expect(logs.last.actionType, 'ADJUST');
    expect(logs.last.note, 'undo');

    await flushSnackBarTimer(tester);
  });

  testWidgets('新增物品：名稱必填；建立後出現在列表且數量含第一批次', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    // 溢位選單 → 新增物品。
    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_add_item')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('new_item_sheet')), findsOneWidget);

    // 表單較長（M3 後可視區更短），捲動到「建立」按鈕再操作。
    // TextField 內部也有 Scrollable，取第一個（sheet 主捲動）。
    final Finder submitScrollable = find
        .descendant(
          of: find.byKey(const Key('new_item_sheet')),
          matching: find.byType(Scrollable),
        )
        .first;
    Future<void> scrollToSubmit() => tester.scrollUntilVisible(
      find.byKey(const Key('new_item_submit')),
      120,
      scrollable: submitScrollable,
    );

    // 名稱空白 → 錯誤且不建立。
    await tester.enterText(find.byKey(const Key('new_item_name_field')), '');
    await scrollToSubmit();
    await tester.tap(find.byKey(const Key('new_item_submit')));
    await tester.pumpAndSettle();
    expect(find.text('名稱不得為空白'), findsOneWidget);
    int itemsInDb = await _countItems(db, seeded.box.id);
    expect(itemsInDb, 0);

    // 填名稱與第一個批次數量 → 建立後出現在列表（總量 5）。
    await tester.enterText(find.byKey(const Key('new_item_name_field')), '衛生紙');
    await tester.enterText(
      find.byKey(const Key('new_item_lot_quantity_field')),
      '5',
    );
    await scrollToSubmit();
    await tester.tap(find.byKey(const Key('new_item_submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('new_item_sheet')), findsNothing);
    expect(find.text('衛生紙'), findsOneWidget);
    expect(find.text('5 件'), findsOneWidget);
    itemsInDb = await _countItems(db, seeded.box.id);
    expect(itemsInDb, 1);
  });

  testWidgets('新增容器：建立後出現在容器區', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);

    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_add_container')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('node_name_field')), '收納盒');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    expect(find.text('收納盒'), findsOneWidget);
    final QueryRow row = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM nodes WHERE name = ? AND node_type = ?',
          variables: [
            Variable.withString('收納盒'),
            Variable.withString('CONTAINER'),
          ],
        )
        .getSingle();
    expect(row.read<int>('cnt'), 1);
  });

  testWidgets('容器選單：改名後 AppBar 標題更新', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('node_name_field')), '衣櫃');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    final Text title = tester.widget<Text>(
      find.byKey(const Key('container_page_title')),
    );
    expect(title.data, '衣櫃');
  });

  testWidgets('容器選單：搬移 picker 不列自己與子孫；搬移成功後返回上一頁', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededNesting seeded = await seedNestedContainers(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_move')));
    await tester.pumpAndSettle();

    // picker：不列自己（置物櫃）與子孫（內盒），只列兩個空間。
    expect(find.byKey(const Key('node_picker_sheet')), findsOneWidget);
    expect(
      find.byKey(Key('node_picker_option_${seeded.box.id}')),
      findsNothing,
    );
    expect(
      find.byKey(Key('node_picker_option_${seeded.inner.id}')),
      findsNothing,
    );
    expect(
      find.byKey(Key('node_picker_option_${seeded.space.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('node_picker_option_${seeded.otherSpace.id}')),
      findsOneWidget,
    );

    // 選「書房」→ 搬移成功 → 返回上一頁（客廳的容器頁）。
    await tester.tap(
      find.byKey(Key('node_picker_option_${seeded.otherSpace.id}')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      seeded.space.id,
    );
    final Node? moved = await DriftNodeRepository(db).getNode(seeded.box.id);
    expect(moved, isNotNull);
    expect(moved!.parentId, seeded.otherSpace.id);
  });

  testWidgets('容器選單：刪除無物品容器後返回上一頁', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delete_confirm')));
    await tester.pumpAndSettle();

    // 返回上一頁（客廳的容器頁），置物櫃已軟刪除。
    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      seeded.space.id,
    );
    final QueryRow row = await db
        .customSelect(
          'SELECT deleted_at FROM nodes WHERE id = ?',
          variables: [Variable.withString(seeded.box.id)],
        )
        .getSingle();
    expect(row.readNullable<int>('deleted_at'), isNotNull);

    await flushSnackBarTimer(tester);
  });

  testWidgets('空間的溢位選單不含「搬移」', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);

    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();

    expect(find.text('搬移'), findsNothing);
    expect(find.text('改名'), findsOneWidget);
    expect(find.text('刪除'), findsOneWidget);
    expect(find.text('新增容器'), findsOneWidget);
    expect(find.text('新增物品'), findsOneWidget);
  });

  testWidgets('點物品名稱 → 導向 /items/<id> 物品詳情頁（P2-3 實作）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededItems seeded = await seedItemsWithLots(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    await tester.tap(find.byKey(Key('item_name_link_${seeded.milk.id}')));
    await tester.pumpAndSettle();

    // P2-3：詳情頁為實作頁——AppBar 標題為物品名稱、頁面主體為詳情內容
    // （不再顯示佔位訊息）。
    expect(find.byType(ItemDetailPage), findsOneWidget);
    expect(
      tester.widget<ItemDetailPage>(find.byType(ItemDetailPage)).itemId,
      seeded.milk.id,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('item_detail_title'))).data,
      '鮮奶',
    );
    expect(find.byKey(const Key('item_detail_body')), findsOneWidget);
    expect(find.textContaining(seeded.milk.id), findsNothing);
  });

  testWidgets('M3：容器頁保留底部殼層與返回鍵；麵包屑點根空間後返回鍵回空間總覽', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    // ① 容器頁為 spaces branch 的子路由：底部殼層可見、AppBar 有返回鍵。
    expect(find.byKey(const Key('shell_tab_1')), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);

    // ② 麵包屑點根空間 → branch 堆疊為 [總覽, 容器]，顯示該空間的容器頁。
    await tester.tap(find.byKey(Key('breadcrumb_${seeded.space.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      seeded.space.id,
    );
    expect(find.byType(BackButton), findsOneWidget);

    // ③ 按返回鍵 → 空間總覽。
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(SpacesPage), findsOneWidget);
  });

  testWidgets('M6：已軟刪除節點 → 顯示 missing state，「返回空間總覽」可回去', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededContainer seeded = await seedSpaceWithContainer(db);
    await DriftTrashRepository(db).softDeleteSubtree(seeded.box.id);
    await pumpApp(tester, db: db);

    // 直接以路由進入已軟刪除的節點（模擬深連結／歷史連結）。
    final BuildContext appContext = tester.element(find.byType(MaterialApp));
    ProviderScope.containerOf(
      appContext,
      listen: false,
    ).read(routerProvider).go('/spaces/${seeded.box.id}');
    await tester.pumpAndSettle();

    expect(find.byType(ContainerPage), findsOneWidget);
    expect(find.byKey(const Key('container_missing_state')), findsOneWidget);
    // M3：殼層仍可見（branch 子路由）。
    expect(find.byKey(const Key('shell_tab_1')), findsOneWidget);

    // 點「返回空間總覽」→ 空間總覽。
    await tester.tap(find.byKey(const Key('missing_back_to_spaces')));
    await tester.pumpAndSettle();
    expect(find.byType(SpacesPage), findsOneWidget);
    expect(find.byKey(const Key('container_missing_state')), findsNothing);
  });

  testWidgets('M1：刪除含物品容器 → 出現「一併刪除／先搬移」分流；先搬移後物品 node_id 改變', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final DriftNodeRepository nodes = DriftNodeRepository(db);
    final DriftItemRepository items = DriftItemRepository(db);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Node box = await nodes.createContainer(
      space.id,
      '置物櫃',
      TemplateType.custom,
    );
    final Item i1 = await items.createItem(nodeId: box.id, name: '相簿');
    final Item i2 = await items.createItem(nodeId: box.id, name: '遙控器');
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, space);
    await openContainerPage(tester, box);

    // M1：物品數由 provider `.future` 取得（不再誤判為 0）→ 兩個選項的
    // 對話框（§4.2 分流），無純刪除按鈕。
    await tester.tap(find.byKey(const Key('container_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_delete')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delete_node_dialog')), findsOneWidget);
    expect(find.byKey(const Key('delete_with_items')), findsOneWidget);
    expect(find.byKey(const Key('delete_move_items_away')), findsOneWidget);
    expect(find.byKey(const Key('delete_confirm')), findsNothing);

    // 「先搬到其他位置」→ picker 選客廳（不在置物櫃子樹內）。
    await tester.tap(find.byKey(const Key('delete_move_items_away')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('node_picker_option_${space.id}')));
    await tester.pumpAndSettle();

    // 刪除完成 → 返回上一頁（客廳的容器頁）。
    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      space.id,
    );

    // 物品 node_id 已改為客廳且作用中；置物櫃已軟刪除。
    final List<QueryRow> itemRows = await db
        .customSelect('SELECT id, node_id, deleted_at FROM items ORDER BY id')
        .get();
    expect(itemRows, hasLength(2));
    for (final QueryRow row in itemRows) {
      expect(row.read<String>('node_id'), space.id);
      expect(row.readNullable<int>('deleted_at'), isNull);
    }
    final QueryRow boxRow = await db
        .customSelect(
          'SELECT deleted_at FROM nodes WHERE id = ?',
          variables: [Variable.withString(box.id)],
        )
        .getSingle();
    expect(boxRow.readNullable<int>('deleted_at'), isNotNull);
    // 種子物品仍在（搬家不是刪除）。
    final Set<String> movedIds = itemRows
        .map((QueryRow row) => row.read<String>('id'))
        .toSet();
    expect(movedIds, containsAll(<String>[i1.id, i2.id]));

    await flushSnackBarTimer(tester);
  });

  testWidgets('m4：quickQuantity 載入中 → 快速 −／＋ 按鈕 disable', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    // 卸載樹前先結束 loading（LIFO：後註冊先執行），避免 provider 在
    // loading 中被 dispose。
    addTearDown(StuckLoadingQuickQuantity.release.complete);
    final SeededItems seeded = await seedItemsWithLots(db);
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        // 讓 provider 停在 loading（build 的 Future 永不完成），驗證
        // 快速 −／＋ 的 onPressed 為 null（m4 並發防護）。
        quickQuantityProvider.overrideWith(StuckLoadingQuickQuantity.new),
      ],
    );
    await openSpacesTab(tester);
    await openSpacePage(tester, seeded.space);
    await openContainerPage(tester, seeded.box);

    expect(find.byKey(Key('quick_minus_${seeded.milk.id}')), findsOneWidget);
    final IconButton minus = tester.widget<IconButton>(
      find.byKey(Key('quick_minus_${seeded.milk.id}')),
    );
    final IconButton plus = tester.widget<IconButton>(
      find.byKey(Key('quick_plus_${seeded.milk.id}')),
    );
    expect(minus.onPressed, isNull);
    expect(plus.onPressed, isNull);
  });

  testWidgets('m1：到期當天的批次徽章顯示「今天到期」（列頭與批次列）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final DriftNodeRepository nodes = DriftNodeRepository(db);
    final DriftItemRepository items = DriftItemRepository(db);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Node box = await nodes.createContainer(
      space.id,
      '置物櫃',
      TemplateType.custom,
    );
    final Item yogurt = await items.createItem(nodeId: box.id, name: '優格');
    await items.addLot(
      yogurt.id,
      quantity: 1,
      // kPumpAppDefaultTime（2026-01-15）當天到期。
      expiryDate: DateTime.utc(2026, 1, 15),
    );

    await pumpApp(tester, db: db);
    await openSpacesTab(tester);
    await openSpacePage(tester, space);
    await openContainerPage(tester, box);

    await tester.tap(find.byKey(Key('item_row_${yogurt.id}')));
    await tester.pumpAndSettle();

    // 列頭徽章（物品最早到期）與批次列徽章皆為「今天到期」。
    expect(find.text('今天到期'), findsNWidgets(2));
    expect(find.textContaining('天後到期'), findsNothing);
  });
}

/// 讀取物品的全部稽核紀錄。
Future<List<InventoryLog>> _logsFor(AppDatabase db, String itemId) {
  return (db.select(
    db.inventoryLogs,
  )..where((tbl) => tbl.itemId.equals(itemId))).get();
}

/// 以畫面（widget 遍歷）順序取出物品 id 清單，供排序斷言。
List<String> itemIdsInOrder(WidgetTester tester) {
  return tester
      .widgetList<ItemTile>(find.byType(ItemTile))
      .map((ItemTile tile) => tile.summary.item.id)
      .toList();
}

/// 永遠停在 loading 的假 notifier（m4：驗證 loading 時快速按鈕 disable）。
///
/// 測試以 `addTearDown(release.complete)` 在卸載樹**之前**結束 loading，
/// 避免 provider 在 loading 中被 dispose 時產生未處理的
/// `ProviderDisposedException`。
final class StuckLoadingQuickQuantity extends QuickQuantityNotifier {
  static final Completer<void> release = Completer<void>();

  @override
  Future<void> build() => release.future;
}

/// 節點內作用中物品數。
Future<int> _countItems(AppDatabase db, String nodeId) async {
  final QueryRow row = await db
      .customSelect(
        'SELECT COUNT(*) AS cnt FROM items WHERE node_id = ? '
        'AND deleted_at IS NULL',
        variables: [Variable.withString(nodeId)],
      )
      .getSingle();
  return row.read<int>('cnt');
}
