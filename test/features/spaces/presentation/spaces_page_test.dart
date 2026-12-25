import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';
import 'package:my_home_inventory/features/spaces/presentation/container_page.dart';
import 'package:my_home_inventory/features/spaces/presentation/spaces_page.dart';

import '../../../helpers/pump_app.dart' show disposeTreeBeforeClose, pumpApp;
import '../../../helpers/test_database.dart';
import 'spaces_page_test_support.dart';

void main() {
  testWidgets('無資料 → 顯示空狀態說明與「新增空間」按鈕', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    expect(find.byType(SpacesPage), findsOneWidget);
    expect(find.byKey(const Key('spaces_empty_state')), findsOneWidget);
    expect(find.text('還沒有任何空間'), findsOneWidget);
    expect(find.text('建立第一個空間，開始整理你的物品'), findsOneWidget);
    expect(find.byKey(const Key('empty_add_space_button')), findsOneWidget);
    expect(find.byKey(const Key('add_space_button')), findsOneWidget);
  });

  testWidgets('載入失敗 → 顯示錯誤狀態與重試按鈕', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        nodeRepositoryProvider.overrideWithValue(BrokenSpacesRepository()),
      ],
    );
    await openSpacesTab(tester);

    expect(find.byKey(const Key('spaces_error_state')), findsOneWidget);
    expect(find.text('載入空間失敗'), findsOneWidget);
    expect(find.text('重試'), findsOneWidget);
  });

  testWidgets('動作失敗（改名被拒）→ 以 SnackBar 顯示錯誤訊息', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final Node space = await seedSpace(db, '客廳');
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        nodeRepositoryProvider.overrideWithValue(
          RenameFailingNodeRepository(DriftNodeRepository(db)),
        ),
      ],
    );
    await openSpacesTab(tester);

    // m2：失敗例外經 FlutterError.reportError 上報（widget 測試環境會把
    // 未預期錯誤記為失敗，故先安裝收集器再觸發動作，並斷言上報內容）。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await tester.tap(find.byKey(Key('space_card_menu_${space.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('改名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('node_name_field')), '起居間');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    // nodeActionsProvider 的 AsyncError 經 ref.listen 轉為 SnackBar，
    // 訊息來自 nodeActionErrorMessage（InvalidMoveException 的 message）。
    expect(find.text('測試用：改名被拒絕'), findsOneWidget);
    // m2：沒有監聽者時錯誤仍上報。
    expect(reported, hasLength(1));
    expect(reported.single.library, 'node_actions');
    // 卡片名稱不變（動作被拒）。
    expect(find.text('客廳'), findsOneWidget);

    await flushSnackBarTimer(tester);
  });

  testWidgets('點「新增空間」→ sheet 恰顯示 8 個範本名稱', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await tester.tap(find.byKey(const Key('add_space_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('space_template_sheet')), findsOneWidget);
    for (final SpaceTemplateData template in kSpaceTemplateData) {
      expect(find.text(template.label), findsOneWidget);
    }
  });

  testWidgets('選冰箱 → 名稱預填「冰箱」→ 確定 → 卡片出現且 DB 為 SPACE/FRIDGE', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await tester.tap(find.byKey(const Key('add_space_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('space_template_FRIDGE')));
    await tester.pumpAndSettle();

    // 名稱對話框開啟，預填範本 defaultName「冰箱」。
    expect(find.byKey(const Key('node_name_dialog')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('node_name_field')))
          .controller!
          .text,
      '冰箱',
    );

    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    // 卡片出現（sheet 與對話框皆已關閉，畫面恰一個「冰箱」）。
    expect(find.byKey(const Key('node_name_dialog')), findsNothing);
    expect(find.text('冰箱'), findsOneWidget);
    expect(find.text('0 件物品 · 0 個容器'), findsOneWidget);

    final QueryRow row = await db
        .customSelect(
          'SELECT node_type, template_type, icon_name, color_hex FROM nodes',
        )
        .getSingle();
    expect(row.read<String>('node_type'), 'SPACE');
    expect(row.read<String>('template_type'), 'FRIDGE');
    expect(row.read<String>('icon_name'), 'FRIDGE');
    expect(
      row.read<String>('color_hex'),
      spaceTemplateDataFor(TemplateType.fridge).colorHex,
    );
  });

  testWidgets('選自訂並輸入「車庫」→ 卡片「車庫」', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await tester.tap(find.byKey(const Key('add_space_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('space_template_CUSTOM')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('node_name_field')), '車庫');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    expect(find.text('車庫'), findsOneWidget);
    final QueryRow row = await db
        .customSelect('SELECT name, template_type FROM nodes')
        .getSingle();
    expect(row.read<String>('name'), '車庫');
    expect(row.read<String>('template_type'), 'CUSTOM');
  });

  testWidgets('名稱清空後確認 → 顯示錯誤且不建立', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await tester.tap(find.byKey(const Key('add_space_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('space_template_CUSTOM')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('node_name_field')), '');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    // 顯示錯誤、對話框未關閉，資料庫沒有新增節點。
    expect(find.text('名稱不得為空白'), findsOneWidget);
    expect(find.byKey(const Key('node_name_dialog')), findsOneWidget);
    final QueryRow count = await db
        .customSelect('SELECT COUNT(*) AS cnt FROM nodes')
        .getSingle();
    expect(count.read<int>('cnt'), 0);
  });

  testWidgets('點卡片 → 導向 /spaces/<nodeId>（容器內容頁帶 nodeId、標題為空間名）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final Node space = await seedSpace(db, '客廳');
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await tester.tap(find.byKey(Key('space_card_${space.id}')));
    await tester.pumpAndSettle();

    expect(find.byType(ContainerPage), findsOneWidget);
    expect(
      tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
      space.id,
    );
    // P2-2 起佔位頁由容器內容頁取代：標題與麵包屑顯示空間名。
    final Text title = tester.widget<Text>(
      find.byKey(const Key('container_page_title')),
    );
    expect(title.data, '客廳');
    expect(find.byKey(Key('breadcrumb_${space.id}')), findsOneWidget);
    // M3：容器頁為 spaces branch 子路由 → 底部殼層仍可見。
    expect(find.byKey(const Key('shell_tab_1')), findsOneWidget);
  });
}
