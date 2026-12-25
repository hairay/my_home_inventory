import 'package:flutter_test/flutter_test.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/shell/app_shell.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/presentation/item_detail_page.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/search/domain/search_repository.dart';
import 'package:my_home_inventory/features/search/presentation/search_page.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/pump_app.dart' show disposeTreeBeforeClose, pumpApp;
import '../../../helpers/test_database.dart';

/// 固定「今天」＝ 2026-01-15 08:30 UTC（與 pumpApp 預設時間一致）。
final DateTime _now = DateTime.utc(2026, 1, 15, 8, 30);

/// 第一次查詢失敗、重試後成功的假 repository：驗證錯誤狀態與「重試」。
final class ErroringSearchRepository implements SearchRepository {
  int attempts = 0;

  @override
  Future<List<SearchHit>> search(String rawQuery) async {
    return const <SearchHit>[];
  }

  @override
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    attempts++;
    if (attempts == 1) {
      return Stream<List<SearchHit>>.error(StateError('查詢失敗'));
    }
    return Stream<List<SearchHit>>.value(const <SearchHit>[]);
  }

  @override
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) => watchWithFilter(rawQuery, filter, now: now).first;

  @override
  Future<void> rebuildItemsFts() async {}
}

/// 計數並轉發的假 repository：證明 debounce 期間不查詢。
final class CountingSearchRepository implements SearchRepository {
  CountingSearchRepository(this._inner);

  final SearchRepository _inner;
  int searchWithFilterCalls = 0;

  @override
  Future<List<SearchHit>> search(String rawQuery) => _inner.search(rawQuery);

  @override
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    searchWithFilterCalls++;
    return _inner.watchWithFilter(rawQuery, filter, now: now);
  }

  @override
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    searchWithFilterCalls++;
    return _inner.searchWithFilter(rawQuery, filter, now: now);
  }

  @override
  Future<void> rebuildItemsFts() => _inner.rebuildItemsFts();
}

typedef SeededSearch = ({
  Node livingRoom,
  Node fridge,
  Node emptyBox,
  Item passport,
  Item milk,
  Item album,
  Item yogurt,
  Tag foodTag,
});

/// 種子資料（createItem／attachTag 皆同步 FTS，無需 rebuild）：
/// * 客廳（空間）下有「冰箱」（含過期鮮奶：低庫存＋已過期＋食物標籤）
///   與「空櫃」（無物品）。
/// * 相簿（客廳直下、書本標籤）與中華民國護照（客廳直下、遠期批次）。
Future<SeededSearch> _seed(AppDatabase db) async {
  final FixedClock clock = FixedClock(_now);
  final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
  final Node livingRoom = await nodes.createSpace('客廳', TemplateType.custom);
  final Node fridge = await nodes.createContainer(
    livingRoom.id,
    '冰箱',
    TemplateType.custom,
  );
  final Node emptyBox = await nodes.createContainer(
    livingRoom.id,
    '空櫃',
    TemplateType.custom,
  );

  final DriftItemRepository items = DriftItemRepository(db, clock: clock);
  final Item passport = await items.createItem(
    nodeId: livingRoom.id,
    name: '中華民國護照',
  );
  await items.addLot(
    passport.id,
    quantity: 1,
    expiryDate: DateTime.utc(2026, 2, 1),
  );
  final Item milk = await items.createItem(
    nodeId: fridge.id,
    name: '過期鮮奶',
    minQuantity: 5,
  );
  await items.addLot(
    milk.id,
    quantity: 2,
    expiryDate: DateTime.utc(2026, 1, 10), // 已過期。
  );
  final Item album = await items.createItem(nodeId: livingRoom.id, name: '相簿');
  // 自訂提醒門檻 30 天：到期日「今天＋10 天」屬快到期（徽章顯示
  // 「10 天後到期」）。
  final Item yogurt = await items.createItem(
    nodeId: livingRoom.id,
    name: '優格',
    remindDaysBefore: 30,
  );
  await items.addLot(
    yogurt.id,
    quantity: 1,
    expiryDate: DateTime.utc(2026, 1, 25),
  );

  final DriftTagRepository tags = DriftTagRepository(db, clock: clock);
  final Tag foodTag = await tags.findOrCreateTag('食物');
  await tags.attachTag(milk.id, foodTag.id);
  await tags.findOrCreateTag('書');
  return (
    livingRoom: livingRoom,
    fridge: fridge,
    emptyBox: emptyBox,
    passport: passport,
    milk: milk,
    album: album,
    yogurt: yogurt,
    foodTag: foodTag,
  );
}

/// 讀取殼層目前作用中的分頁 index（與 app_shell_test 同一輔助；go_router
/// 把非作用中 branch 包在 Offstage 內，故以永遠在舞台上的 AppShell 為錨點）。
int currentTabIndex(WidgetTester tester) {
  final AppShell shell = tester.widget<AppShell>(find.byType(AppShell));
  final IndexedStack stack = tester.widget<IndexedStack>(
    find.descendant(
      of: find.byType(AppShell),
      matching: find.byType(IndexedStack),
    ),
  );
  expect(stack.index, equals(shell.navigationShell.currentIndex));
  return shell.navigationShell.currentIndex;
}

Future<void> goToSearchTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('shell_tab_2')));
  await tester.pumpAndSettle();
}

Future<void> openFilterPanel(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('search_filter_button')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('filter_panel')), findsOneWidget);
}

Future<void> pickLocation(WidgetTester tester, Node node) async {
  await tester.tap(find.byKey(const Key('filter_location_row')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('node_picker_sheet')), findsOneWidget);
  await tester.tap(find.byKey(Key('node_picker_option_${node.id}')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('node_picker_sheet')), findsNothing);
}

Future<void> applyFilter(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('filter_apply')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('filter_panel')), findsNothing);
}

void main() {
  testWidgets('初始（無查詢無篩選）顯示提示文案，篩選按鈕無徽章', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    expect(find.byKey(const Key('search_idle_hint')), findsOneWidget);
    expect(find.text('輸入關鍵字或設定篩選條件'), findsOneWidget);
    expect(find.byKey(const Key('search_filter_badge')), findsNothing);
    expect(find.byKey(const Key('search_result_list')), findsNothing);
    // TextField 帶「搜尋」label（審查 H）。
    final TextField field = tester.widget<TextField>(
      find.byKey(const Key('search_text_field')),
    );
    expect(field.decoration?.labelText, '搜尋');
  });

  testWidgets('輸入「護照」（2 字）→ LIKE 結果；3 字查詢 → FTS 結果；250ms 內不查詢（debounce）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    final CountingSearchRepository counting = CountingSearchRepository(
      DriftSearchRepository(db),
    );
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        searchRepositoryProvider.overrideWithValue(counting),
      ],
    );
    await goToSearchTab(tester);
    expect(counting.searchWithFilterCalls, 0);

    // 輸入 2 字「護照」：250ms 內不得觸發查詢。
    await tester.enterText(find.byKey(const Key('search_text_field')), '護照');
    await tester.pump(const Duration(milliseconds: 100));
    expect(counting.searchWithFilterCalls, 0, reason: 'debounce 250ms 內不查詢');

    // 停頓超過 250ms → 查詢一次，出現 LIKE 結果。
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(counting.searchWithFilterCalls, 1);
    expect(find.text('中華民國護照'), findsOneWidget);
    expect(find.text('過期鮮奶'), findsNothing);
    expect(find.text('共 1 筆'), findsOneWidget);
    expect(find.byKey(Key('search_hit_${seeded.passport.id}')), findsOneWidget);

    // 輸入 3 字「民國護」→ FTS 路由；debounce 期間沿用前一次結果。
    await tester.enterText(find.byKey(const Key('search_text_field')), '民國護');
    await tester.pump(const Duration(milliseconds: 100));
    expect(counting.searchWithFilterCalls, 1);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(counting.searchWithFilterCalls, 2);
    expect(find.text('中華民國護照'), findsOneWidget);
  });

  testWidgets('位置篩選：結果縮小至該節點子樹，徽章顯示 1', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await openFilterPanel(tester);
    await pickLocation(tester, seeded.fridge);
    await applyFilter(tester);

    // 只剩冰箱子樹內的過期鮮奶（含麵包屑、數量與已過期徽章）。
    expect(find.text('過期鮮奶'), findsOneWidget);
    expect(find.text('客廳 / 冰箱'), findsOneWidget);
    expect(find.text('2 件'), findsOneWidget);
    expect(find.text('已過期'), findsOneWidget);
    expect(find.text('中華民國護照'), findsNothing);
    expect(find.text('相簿'), findsNothing);
    expect(find.text('共 1 筆'), findsOneWidget);
    expect(find.byKey(const Key('search_filter_badge')), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('低庫存篩選：切換後僅回低庫存物品', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await openFilterPanel(tester);
    await tester.tap(find.byKey(const Key('filter_low_stock_switch')));
    await tester.pumpAndSettle();
    await applyFilter(tester);

    // 過期鮮奶（門檻 5、總量 2）為唯一低庫存物品。
    expect(find.text('過期鮮奶'), findsOneWidget);
    expect(find.text('中華民國護照'), findsNothing);
    expect(find.text('相簿'), findsNothing);
    expect(find.text('共 1 筆'), findsOneWidget);
    expect(find.byKey(const Key('search_filter_badge')), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('標籤篩選：僅回帶該標籤的物品（any-of 單選）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await openFilterPanel(tester);
    await tester.tap(find.byKey(Key('filter_tag_chip_${seeded.foodTag.id}')));
    await tester.pumpAndSettle();
    await applyFilter(tester);

    expect(find.text('過期鮮奶'), findsOneWidget);
    expect(find.text('中華民國護照'), findsNothing);
    expect(find.text('相簿'), findsNothing);
    expect(find.text('共 1 筆'), findsOneWidget);
  });

  testWidgets('「清除全部」→ 徽章消失、回到查詢的全部結果', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    // 查詢「護照」命中 1 筆。
    await tester.enterText(find.byKey(const Key('search_text_field')), '護照');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('共 1 筆'), findsOneWidget);

    // 設定位置篩選（冰箱子樹）→ 護照不在冰箱內 → 0 筆（篩選仍作用）。
    await openFilterPanel(tester);
    await pickLocation(tester, seeded.fridge);
    await applyFilter(tester);
    expect(find.byKey(const Key('search_empty_state')), findsOneWidget);
    expect(find.byKey(const Key('search_filter_badge')), findsOneWidget);

    // 開啟面板 → 清除全部 → 套用：回到查詢的全部結果（1 筆）。
    await openFilterPanel(tester);
    await tester.tap(find.byKey(const Key('filter_clear_all')));
    await tester.pumpAndSettle();
    // 條件即時重設：低庫存開關關閉。
    final Switch switchWidget = tester.widget<Switch>(
      find.descendant(
        of: find.byKey(const Key('filter_low_stock_switch')),
        matching: find.byType(Switch),
      ),
    );
    expect(switchWidget.value, isFalse);
    await applyFilter(tester);

    expect(find.byKey(const Key('search_filter_badge')), findsNothing);
    expect(find.byKey(Key('search_hit_${seeded.passport.id}')), findsOneWidget);
    expect(find.text('共 1 筆'), findsOneWidget);
  });

  testWidgets('篩選按鈕徽章隨條件數變化：兩個條件顯示 2', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await openFilterPanel(tester);
    // 條件一：低庫存。
    await tester.tap(find.byKey(const Key('filter_low_stock_switch')));
    await tester.pumpAndSettle();
    // 條件二：位置（冰箱子樹）。
    await pickLocation(tester, seeded.fridge);
    await applyFilter(tester);

    expect(find.byKey(const Key('search_filter_badge')), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    // 兩條件交集仍為過期鮮奶。
    expect(find.text('過期鮮奶'), findsOneWidget);
    expect(find.text('相簿'), findsNothing);
  });

  testWidgets('自訂提醒天數 30：徽章依物品門檻顯示「10 天後到期」（審查 B）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await tester.enterText(find.byKey(const Key('search_text_field')), '優格');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // 到期日 2026-01-25、今天 2026-01-15、自訂門檻 30 → 快到期（10 天後），
    // 不得以預設門檻顯示「有效」。
    expect(find.byKey(Key('search_hit_${seeded.yogurt.id}')), findsOneWidget);
    expect(find.text('10 天後到期'), findsOneWidget);
    expect(find.text('有效'), findsNothing);
    expect(find.text('共 1 筆'), findsOneWidget);
  });

  testWidgets('查詢失敗顯示錯誤狀態，「重試」後恢復（審查 G）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _seed(db);
    final ErroringSearchRepository erroring = ErroringSearchRepository();
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        searchRepositoryProvider.overrideWithValue(erroring),
      ],
    );
    await goToSearchTab(tester);

    await tester.enterText(find.byKey(const Key('search_text_field')), '護照');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // 第一次查詢失敗 → 錯誤狀態與「重試」按鈕。
    expect(find.byKey(const Key('search_error_state')), findsOneWidget);
    expect(find.text('搜尋失敗，請調整條件後重試'), findsOneWidget);
    expect(erroring.attempts, 1);

    // 點「重試」→ invalidate provider → 第二次查詢成功（回空清單）→
    // 錯誤狀態轉為空結果（查詢仍為「護照」）。
    await tester.tap(find.byKey(const Key('search_retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_error_state')), findsNothing);
    expect(erroring.attempts, 2);
    expect(find.byKey(const Key('search_empty_state')), findsOneWidget);
    expect(find.text('沒有符合的物品'), findsOneWidget);
  });

  testWidgets('無結果顯示空狀態與「清除篩選」動作；點擊後回到提示', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    // 位置篩選到無物品的空櫃 → 無結果。
    await openFilterPanel(tester);
    await pickLocation(tester, seeded.emptyBox);
    await applyFilter(tester);

    expect(find.byKey(const Key('search_empty_state')), findsOneWidget);
    expect(find.text('沒有符合的物品'), findsOneWidget);
    expect(find.byKey(const Key('search_clear_filters')), findsOneWidget);

    // 清除篩選 → 回到無查詢無篩選的提示狀態。
    await tester.tap(find.byKey(const Key('search_clear_filters')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search_idle_hint')), findsOneWidget);
    expect(find.byKey(const Key('search_filter_badge')), findsNothing);
    expect(find.byKey(const Key('search_clear_filters')), findsNothing);
  });

  testWidgets('資料變動後即時串流更新結果（改名反映於搜尋頁，審查 C）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await tester.enterText(find.byKey(const Key('search_text_field')), '護照');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('search_hit_${seeded.passport.id}')), findsOneWidget);

    // 於詳情頁外改名（typed repository：同交易刷新 FTS 並通知 stream）→
    // 常駐的搜尋分頁不必重查即顯示新名稱。
    final DriftItemRepository items = DriftItemRepository(
      db,
      clock: FixedClock(_now),
    );
    await items.updateItem(seeded.passport.id, name: '護照影本');
    await tester.pumpAndSettle();

    expect(find.text('護照影本'), findsOneWidget);
    expect(find.text('中華民國護照'), findsNothing);
    expect(find.text('共 1 筆'), findsOneWidget);
  });

  testWidgets('點擊結果 → 導向 /items/<id>', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SeededSearch seeded = await _seed(db);
    await pumpApp(tester, db: db);
    await goToSearchTab(tester);

    await tester.enterText(find.byKey(const Key('search_text_field')), '護照');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(Key('search_hit_${seeded.passport.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(ItemDetailPage), findsOneWidget);
    expect(
      tester.widget<ItemDetailPage>(find.byType(ItemDetailPage)).itemId,
      seeded.passport.id,
    );
  });

  testWidgets('回歸：從首頁搜尋列點擊 → 切換到搜尋分頁', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _seed(db);
    await pumpApp(tester, db: db);

    expect(currentTabIndex(tester), 0);
    await tester.tap(find.byKey(const Key('home_search_bar')));
    await tester.pumpAndSettle();

    expect(find.byType(SearchPage), findsOneWidget);
    expect(currentTabIndex(tester), 2);
    expect(find.byKey(const Key('search_idle_hint')), findsOneWidget);
  });
}
