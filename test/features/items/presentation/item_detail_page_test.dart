import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/router.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/item_patch.dart';
import 'package:my_home_inventory/features/items/domain/log_action_label.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/pump_app.dart'
    show disposeTreeBeforeClose, kPumpAppDefaultTime, pumpApp;
import '../../../helpers/test_database.dart';

/// 場景：客廳 → 置物櫃 → 物品「防水相機」（notes 放在防水袋、保固期
/// 2027-05-01；L1 快到期 qty 2（needs_confirm）、L2 有效 qty 3）；
/// 置物櫃下另有子容器「內盒」，根層另有空間「書房」（搬移 picker 用）。
typedef SeededDetail = ({
  Node space,
  Node box,
  Node inner,
  Node otherSpace,
  Item item,
  ItemLot lot1,
  ItemLot lot2,
});

/// 物品詳情與編輯頁（P2-3）Widget 測試：TC-UI-01 動態欄位顯示開關、
/// 批次（含「請確認」徽章）、快速加減＋Undo、新增／編輯批次、編輯物品
/// 與清空欄位、標籤、異動紀錄、搬移、軟刪除與 missing state。
void main() {
  Future<SeededDetail> seedDetailItem(AppDatabase db) async {
    // 種子使用與 pumpApp 一致的固定時間：異動紀錄的排序斷言依賴
    // created_at（＋插入順序收尾）與 App 動作一致。
    final FixedClock clock = FixedClock(kPumpAppDefaultTime);
    final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Node box = await nodes.createContainer(
      space.id,
      '置物櫃',
      TemplateType.custom,
    );
    final Node inner = await nodes.createContainer(
      box.id,
      '內盒',
      TemplateType.custom,
    );
    final Node otherSpace = await nodes.createSpace('書房', TemplateType.custom);
    final DriftItemRepository items = DriftItemRepository(db, clock: clock);
    final Item item = await items.createItem(
      nodeId: box.id,
      name: '防水相機',
      notes: '放在防水袋',
    );
    await items.patchItem(
      item.id,
      ItemPatch(warrantyDate: Value(DateTime.utc(2027, 5, 1))),
    );
    final ItemLot lot1 = await items.addLot(
      item.id,
      quantity: 2,
      expiryDate: DateTime.utc(2026, 1, 18),
      expiryNeedsConfirm: true,
    );
    final ItemLot lot2 = await items.addLot(
      item.id,
      quantity: 3,
      expiryDate: DateTime.utc(2026, 12, 31),
    );
    return (
      space: space,
      box: box,
      inner: inner,
      otherSpace: otherSpace,
      item: item,
      lot1: lot1,
      lot2: lot2,
    );
  }

  /// 以真實路由 `go('/items/<id>')` 進入詳情頁（模擬深連結）。
  Future<void> openItemDetail(WidgetTester tester, String itemId) async {
    final BuildContext appContext = tester.element(find.byType(MaterialApp));
    ProviderScope.containerOf(
      appContext,
      listen: false,
    ).read(routerProvider).go('/items/$itemId');
    await tester.pumpAndSettle();
  }

  Future<Item?> itemRow(AppDatabase db, String id) async {
    return (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();
  }

  Future<int> ftsRowCount(AppDatabase db, String itemId) async {
    final QueryRow row = await db
        .customSelect(
          'SELECT COUNT(*) AS cnt FROM items_fts WHERE item_id = ?',
          variables: [Variable.withString(itemId)],
          readsFrom: {db.itemsFts},
        )
        .getSingle();
    return row.read<int>('cnt');
  }

  Future<List<InventoryLog>> logsOf(AppDatabase db, String itemId) async {
    return (db.select(db.inventoryLogs)
          ..where((tbl) => tbl.itemId.equals(itemId))
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.createdAt),
            (tbl) => OrderingTerm.asc(tbl.rowId),
          ]))
        .get();
  }

  /// 編輯表單較長，捲動到「儲存」按鈕（取 sheet 內第一個 Scrollable，
  /// 即外層 SingleChildScrollView）。
  Future<void> scrollToSubmit(WidgetTester tester) => tester.scrollUntilVisible(
    find.byKey(const Key('item_edit_submit')),
    120,
    scrollable: find
        .descendant(
          of: find.byKey(const Key('item_edit_sheet')),
          matching: find.byType(Scrollable),
        )
        .first,
  );

  /// 確保欄位可見後輸入文字（sheet 內欄位可能低於視窗下緣）。
  Future<void> enterField(
    WidgetTester tester,
    Key fieldKey,
    String text,
  ) async {
    await tester.ensureVisible(find.byKey(fieldKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(fieldKey), text);
  }

  /// 讓 SnackBar 的 5 秒 timer 在測試結束前觸發並播完動畫。
  Future<void> flushSnackBarTimer(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  /// 捲動詳情頁主列表（外層 ListView）直到 [key] 進入可視範圍
  /// （ListView 為 lazy：異動紀錄區在折疊線以下時尚未建構）。
  Future<void> scrollBodyTo(WidgetTester tester, Key key) =>
      tester.scrollUntilVisible(
        find.byKey(key),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('item_detail_body')),
              matching: find.byType(Scrollable),
            )
            .first,
      );

  testWidgets('TC-UI-01（group ①）：關閉「保固期」→ UI 隱藏但 DB 保留；編輯名稱後原值不變；重新開啟以原值顯示', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // ① 詳情顯示「保固期 2027-05-01」（欄位列：標籤＋值）。
    expect(find.byKey(const Key('item_field_warranty_date')), findsOneWidget);
    expect(find.text('保固期'), findsOneWidget);
    expect(find.text('2027-05-01'), findsOneWidget);

    // ② 開「欄位顯示」sheet，關閉「保固期」開關。
    await tester.tap(find.byKey(const Key('item_field_visibility_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('field_visibility_sheet')), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('field_visibility_switch_warrantyDate')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('field_visibility_close')));
    await tester.pumpAndSettle();

    // ③ 該欄位從詳情頁消失。
    expect(find.byKey(const Key('item_field_warranty_date')), findsNothing);
    expect(find.text('2027-05-01'), findsNothing);

    // ④ DB 中 warranty_date 仍為 2027-05-01（隱藏欄位不刪除已存值）。
    expect((await itemRow(db, seeded.item.id))!.warrantyDate, '2027-05-01');

    // ⑤ 編輯名稱並儲存 → warranty_date 與 notes 都不變。
    await tester.tap(find.byKey(const Key('item_edit_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_edit_sheet')), findsOneWidget);
    // 隱藏欄位不出現在表單。
    expect(find.byKey(const Key('item_edit_warranty_button')), findsNothing);
    await enterField(tester, const Key('item_edit_name_field'), '潛水相機');
    await scrollToSubmit(tester);
    await tester.tap(find.byKey(const Key('item_edit_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_edit_sheet')), findsNothing);
    final Item row = (await itemRow(db, seeded.item.id))!;
    expect(row.name, '潛水相機');
    expect(row.warrantyDate, '2027-05-01');
    expect(row.notes, '放在防水袋');

    // ⑥ 重新開啟「保固期」→ 以原值顯示。
    await tester.tap(find.byKey(const Key('item_field_visibility_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('field_visibility_switch_warrantyDate')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('field_visibility_switch_warrantyDate')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('field_visibility_close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_field_warranty_date')), findsOneWidget);
    expect(find.text('2027-05-01'), findsOneWidget);
  });

  testWidgets('TC-UI-01（group ②）：關閉「備註」→ 編輯表單不含備註欄位，儲存不誤清 DB 備註', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // 關閉「備註」開關。
    await tester.tap(find.byKey(const Key('item_field_visibility_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('field_visibility_switch_notes')),
    );
    await tester.tap(find.byKey(const Key('field_visibility_switch_notes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('field_visibility_close')));
    await tester.pumpAndSettle();

    // 詳情頁備註列消失；編輯表單不含備註欄位。
    expect(find.byKey(const Key('item_field_notes')), findsNothing);
    await tester.tap(find.byKey(const Key('item_edit_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_edit_notes_field')), findsNothing);

    // 儲存（其餘欄位未修改）→ patch 為空：不寫 UPDATE log、notes 保留。
    final int logsBefore = (await logsOf(
      db,
      seeded.item.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').length;
    await scrollToSubmit(tester);
    await tester.tap(find.byKey(const Key('item_edit_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_edit_sheet')), findsNothing);
    final Item row = (await itemRow(db, seeded.item.id))!;
    expect(row.notes, '放在防水袋');
    expect(row.warrantyDate, '2027-05-01');
    final int logsAfter = (await logsOf(
      db,
      seeded.item.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').length;
    expect(logsAfter, logsBefore);
  });

  testWidgets('批次顯示數量／到期徽章／「請確認」徽章；點「請確認」→ DB 旗標 false、徽章消失、log 出現', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // 批次列：數量、效期徽章（2026-01-18 距今 3 天）、請確認徽章。
    expect(find.text('2 件'), findsOneWidget);
    expect(find.text('3 天後到期'), findsOneWidget);
    expect(
      find.byKey(Key('lot_confirm_badge_${seeded.lot1.id}')),
      findsOneWidget,
    );
    expect(find.text('請確認'), findsOneWidget);
    // L2 無待確認旗標。
    expect(
      find.byKey(Key('lot_confirm_badge_${seeded.lot2.id}')),
      findsNothing,
    );

    // 點「請確認」→ DB 旗標 false、徽章消失、UPDATE log（confirm_expiry）出現。
    await tester.tap(find.byKey(Key('lot_confirm_badge_${seeded.lot1.id}')));
    await tester.pumpAndSettle();

    final ItemLot lot = await items
        .getLot(seeded.lot1.id)
        .then((ItemLot? value) => value!);
    expect(lot.expiryNeedsConfirm, isFalse);
    expect(
      find.byKey(Key('lot_confirm_badge_${seeded.lot1.id}')),
      findsNothing,
    );
    final List<InventoryLog> logs = (await logsOf(
      db,
      seeded.item.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').toList();
    expect(logs, isNotEmpty);
    expect(logs.last.note, 'confirm_expiry');
    // 異動紀錄區顯示該筆「更新」（區塊在折疊線以下，先捲動到該列）。
    await scrollBodyTo(tester, Key('log_row_${logs.last.id}'));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('log_row_${logs.last.id}')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(Key('log_action_${logs.last.id}'))).data,
      logActionLabel('UPDATE'),
    );
  });

  testWidgets('單批 −／＋／用完 + Undo：DB 驗證與 undo 紀錄', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // −：L1 2 → 1；Undo 還原。
    await tester.tap(find.byKey(Key('lot_minus_${seeded.lot1.id}')));
    await tester.pumpAndSettle();
    expect((await items.getLot(seeded.lot1.id))!.quantity, 1);
    await tester.tap(find.byKey(const Key('undo_action')));
    await tester.pumpAndSettle();
    expect((await items.getLot(seeded.lot1.id))!.quantity, 2);
    List<InventoryLog> logs = await logsOf(db, seeded.item.id);
    expect(logs.where((InventoryLog log) => log.note == 'undo'), isNotEmpty);

    // ＋：L2 3 → 4；Undo 還原。
    await tester.tap(find.byKey(Key('lot_plus_${seeded.lot2.id}')));
    await tester.pumpAndSettle();
    expect((await items.getLot(seeded.lot2.id))!.quantity, 4);
    await tester.tap(find.byKey(const Key('undo_action')));
    await tester.pumpAndSettle();
    expect((await items.getLot(seeded.lot2.id))!.quantity, 3);

    // 用完：L1 2 → 0；Undo 還原。
    await tester.tap(find.byKey(Key('lot_consume_all_${seeded.lot1.id}')));
    await tester.pumpAndSettle();
    expect((await items.getLot(seeded.lot1.id))!.quantity, 0);
    await tester.tap(find.byKey(const Key('undo_action')));
    await tester.pumpAndSettle();
    expect((await items.getLot(seeded.lot1.id))!.quantity, 2);
    logs = await logsOf(db, seeded.item.id);
    expect(logs.last.actionType, 'ADJUST');
    expect(logs.last.note, 'undo');

    await flushSnackBarTimer(tester);
  });

  testWidgets('新增批次（重用 sheet）→ 出現於批次區', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    await tester.tap(find.byKey(const Key('add_lot_from_list_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_lot_sheet')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('add_lot_quantity_field')),
      '5',
    );
    await tester.tap(find.byKey(const Key('add_lot_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add_lot_sheet')), findsNothing);

    final List<ItemLot> lots = await items.activeLots(seeded.item.id);
    expect(lots, hasLength(3));
    final ItemLot added = lots.last; // 無到期日 → FEFO 排最後。
    expect(added.quantity, 5);
    expect(find.byKey(Key('lot_quantity_${added.id}')), findsOneWidget);
    expect(find.text('5 件'), findsOneWidget);
  });

  testWidgets('編輯批次：改到期日與價格 → DB 更新且 log note 列出欄位', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    await tester.tap(find.byKey(Key('lot_edit_${seeded.lot1.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_edit_sheet')), findsOneWidget);

    // 單價 123.5。
    await tester.enterText(
      find.byKey(const Key('lot_edit_price_field')),
      '123.5',
    );

    // 到期日 → DatePicker 選 20 日 → 確定。
    await tester.tap(find.byKey(const Key('lot_edit_expiry_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('20'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('lot_edit_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_edit_sheet')), findsNothing);

    final ItemLot lot = await items
        .getLot(seeded.lot1.id)
        .then((ItemLot? value) => value!);
    expect(lot.expiryDate, '2026-01-20');
    expect(lot.price, 123.5);
    final List<InventoryLog> updates = (await logsOf(
      db,
      seeded.item.id,
    )).where((InventoryLog log) => log.actionType == 'UPDATE').toList();
    expect(updates.last.note, 'expiry_date,price');
  });

  testWidgets('編輯物品：改名／門檻／提醒天數 → DB 更新；清空備註 → null；名稱空白／提醒天數 31 → 錯誤不儲存', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // ① 改名＋門檻＋提醒天數 → 儲存。
    await tester.tap(find.byKey(const Key('item_edit_button')));
    await tester.pumpAndSettle();
    await enterField(tester, const Key('item_edit_name_field'), '潛水相機 Pro');
    await enterField(tester, const Key('item_edit_min_quantity_field'), '2');
    await enterField(tester, const Key('item_edit_remind_days_field'), '7');
    await scrollToSubmit(tester);
    await tester.tap(find.byKey(const Key('item_edit_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_edit_sheet')), findsNothing);
    Item row = (await itemRow(db, seeded.item.id))!;
    expect(row.name, '潛水相機 Pro');
    expect(row.minQuantity, 2.0);
    expect(row.remindDaysBefore, 7);

    // ② 清空備註 → DB 為 null。
    await tester.tap(find.byKey(const Key('item_edit_button')));
    await tester.pumpAndSettle();
    await enterField(tester, const Key('item_edit_notes_field'), '');
    await scrollToSubmit(tester);
    await tester.tap(find.byKey(const Key('item_edit_submit')));
    await tester.pumpAndSettle();
    row = (await itemRow(db, seeded.item.id))!;
    expect(row.notes, isNull);

    // ③ 名稱空白 → 錯誤且不儲存；提醒天數 31 → 錯誤且不儲存。
    await tester.tap(find.byKey(const Key('item_edit_button')));
    await tester.pumpAndSettle();
    await enterField(tester, const Key('item_edit_name_field'), '   ');
    await enterField(tester, const Key('item_edit_remind_days_field'), '31');
    await scrollToSubmit(tester);
    await tester.tap(find.byKey(const Key('item_edit_submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_edit_sheet')), findsOneWidget);
    expect(find.text('名稱不得為空白'), findsOneWidget);
    expect(find.text('提醒天數限 1–30'), findsOneWidget);
    row = (await itemRow(db, seeded.item.id))!;
    expect(row.name, '潛水相機 Pro'); // 名稱未變。
  });

  testWidgets('標籤：建立並附加 → chips 出現、item_tags 有列、可由搜尋查得；移除 → 消失', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    final DriftSearchRepository search = DriftSearchRepository(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // 開標籤管理 sheet → 輸入新標籤名稱 → 建立並附加。
    await tester.tap(find.byKey(const Key('item_tags_manage_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tag_manager_sheet')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('tag_new_name_field')), '露營用品');
    await tester.tap(find.byKey(const Key('tag_new_submit')));
    await tester.pumpAndSettle();

    // chips 出現（tag id 由 DB 取得）。
    final Tag tag = await db.select(db.tags).getSingle();
    expect(find.byKey(Key('item_tag_chip_${tag.id}')), findsOneWidget);
    // item_tags 有列。
    final List<ItemTag> links = await (db.select(
      db.itemTags,
    )..where((tbl) => tbl.itemId.equals(seeded.item.id))).get();
    expect(links, hasLength(1));
    expect(links.single.tagId, tag.id);
    // 可由搜尋查得（FTS tag_names 立即反映）。
    final List<SearchHit> hits = await search.search('露營用品');
    expect(hits, hasLength(1));
    expect(hits.single.itemId, seeded.item.id);

    // 取消勾選 → chip 消失、搜尋查無。
    await tester.tap(find.byKey(Key('tag_check_${tag.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('item_tag_chip_${tag.id}')), findsNothing);
    expect(await search.search('露營用品'), isEmpty);
    // item_tags 列保留（軟刪除）。
    final List<ItemTag> afterDetach = await (db.select(
      db.itemTags,
    )..where((tbl) => tbl.itemId.equals(seeded.item.id))).get();
    expect(afterDetach, hasLength(1));
    expect(afterDetach.single.deletedAt, isNotNull);

    await tester.tap(find.byKey(const Key('tag_manager_close')));
    await tester.pumpAndSettle();
  });

  testWidgets('異動紀錄：執行數個動作後以 zh-TW 標籤顯示且最新在前', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    final DriftItemRepository items = DriftItemRepository(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // 執行兩個動作：批次 ＋（ADJUST）＋ repository 改名（UPDATE）。
    await tester.tap(find.byKey(Key('lot_plus_${seeded.lot2.id}')));
    await tester.pumpAndSettle();
    await flushSnackBarTimer(tester);
    await items.patchItem(seeded.item.id, const ItemPatch(name: Value('改名相機')));
    await tester.pumpAndSettle();

    // 依插入順序（時間同為 FixedClock，rowid 收尾）：CREATE →
    // UPDATE(種子保固期) → RESTOCK(l1) → RESTOCK(l2) → ADJUST(＋) →
    // UPDATE(改名)；最新在最後。
    final List<InventoryLog> logs = await logsOf(db, seeded.item.id);
    expect(logs.map((InventoryLog log) => log.actionType).toList(), <String>[
      'CREATE',
      'UPDATE',
      'RESTOCK',
      'RESTOCK',
      'ADJUST',
      'UPDATE',
    ]);

    // 列表（最新在前）：最新列在次新列之上，動作標籤為 zh-TW。
    final InventoryLog newest = logs.last;
    final InventoryLog secondNewest = logs[logs.length - 2];
    await scrollBodyTo(tester, Key('log_row_${newest.id}'));
    await tester.pumpAndSettle();
    final Offset newestPos = tester.getTopLeft(
      find.byKey(Key('log_row_${newest.id}')),
    );
    final Offset olderPos = tester.getTopLeft(
      find.byKey(Key('log_row_${secondNewest.id}')),
    );
    expect(newestPos.dy, lessThan(olderPos.dy));
    expect(
      tester.widget<Text>(find.byKey(Key('log_action_${newest.id}'))).data,
      logActionLabel('UPDATE'),
    );
    expect(
      tester
          .widget<Text>(find.byKey(Key('log_action_${secondNewest.id}')))
          .data,
      logActionLabel('ADJUST'),
    );
    expect(find.text('更新'), findsNWidgets(2));
    expect(find.text('調整'), findsOneWidget);
    expect(find.text('補貨'), findsNWidgets(2));
    expect(find.text('建立'), findsOneWidget);
  });

  testWidgets('搬移：picker 隱藏當前節點（子容器與其他空間仍可選）→ node_id 改變、麵包屑更新', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // 開啟選單 → 搬移 → picker：不列出物品所在節點（置物櫃），但其子容
    // 器（內盒）、上層空間（客廳）與其他空間（書房）皆為候選。
    await tester.tap(find.byKey(const Key('item_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_move_item')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('node_picker_sheet')), findsOneWidget);
    expect(
      find.byKey(Key('node_picker_option_${seeded.box.id}')),
      findsNothing,
      reason: '物品所在節點不應出現在候選（顯示層過濾）',
    );
    expect(
      find.byKey(Key('node_picker_option_${seeded.inner.id}')),
      findsOneWidget,
      reason: '所在節點的子容器是合法目標，不可被隱藏',
    );
    expect(
      find.byKey(Key('node_picker_option_${seeded.space.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(Key('node_picker_option_${seeded.otherSpace.id}')),
      findsOneWidget,
    );

    // 選「客廳」→ node_id 改變、麵包屑更新、顯示成功 SnackBar。
    await tester.tap(find.byKey(Key('node_picker_option_${seeded.space.id}')));
    await tester.pumpAndSettle();
    final Item? row = await itemRow(db, seeded.item.id);
    expect(row!.nodeId, seeded.space.id);
    expect(
      tester.widget<Text>(find.byKey(const Key('item_breadcrumb'))).data,
      '客廳',
    );
    expect(find.byKey(const Key('item_moved_snackbar')), findsOneWidget);

    await flushSnackBarTimer(tester);
  });

  testWidgets('軟刪除：取消不刪除；確認後物品與批次 deleted_at 已設、FTS 無該列、頁面返回', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    await pumpApp(tester, db: db);
    await openItemDetail(tester, seeded.item.id);

    // 選單 → 刪除 → 對話框（取消鍵 autofocus）→ 取消：不刪除。
    await tester.tap(find.byKey(const Key('item_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_delete_item')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_delete_dialog')), findsOneWidget);
    final TextButton cancel = tester.widget<TextButton>(
      find.byKey(const Key('item_delete_cancel')),
    );
    expect(cancel.autofocus, isTrue);
    await tester.tap(find.byKey(const Key('item_delete_cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('item_delete_dialog')), findsNothing);
    expect((await itemRow(db, seeded.item.id))!.deletedAt, isNull);

    // 再次開啟 → 確認 → 物品與批次軟刪除、FTS 移除、頁面返回首頁。
    await tester.tap(find.byKey(const Key('item_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu_delete_item')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('item_delete_confirm')));
    await tester.pumpAndSettle();

    expect((await itemRow(db, seeded.item.id))!.deletedAt, isNotNull);
    final ItemLot? lot = await (db.select(
      db.itemLots,
    )..where((tbl) => tbl.id.equals(seeded.lot1.id))).getSingleOrNull();
    expect(lot!.deletedAt, isNotNull);
    expect(await ftsRowCount(db, seeded.item.id), 0);
    expect(find.byKey(const Key('item_detail_body')), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(const Key('item_deleted_snackbar')), findsOneWidget);

    await flushSnackBarTimer(tester);
  });

  testWidgets('不存在／已刪除物品 → missing state，可返回', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededDetail seeded = await seedDetailItem(db);
    // 先軟刪除（模擬從舊連結進入已刪除物品）。
    await DriftTrashRepository(db).softDeleteItem(seeded.item.id);
    await pumpApp(tester, db: db);

    // 不存在的 id → missing state。
    await openItemDetail(tester, 'nonexistent-id');
    expect(find.byKey(const Key('item_missing_state')), findsOneWidget);
    expect(find.byKey(const Key('item_detail_body')), findsNothing);

    // 已刪除的 id → 同樣 missing state。
    await openItemDetail(tester, seeded.item.id);
    expect(find.byKey(const Key('item_missing_state')), findsOneWidget);

    // 點「返回」→ 首頁。
    await tester.tap(find.byKey(const Key('item_missing_back')));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byKey(const Key('item_missing_state')), findsNothing);
  });
}
