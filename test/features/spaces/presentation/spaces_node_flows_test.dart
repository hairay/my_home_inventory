import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';
import 'package:my_home_inventory/features/spaces/presentation/move_node_sheet.dart';

import '../../../helpers/pump_app.dart' show disposeTreeBeforeClose, pumpApp;
import '../../../helpers/test_database.dart';
import 'spaces_page_test_support.dart';

void main() {
  testWidgets('選單 → 改名 → 輸入新名 → 卡片即時更新', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final Node space = await seedSpace(db, '客廳');
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await tester.tap(find.byKey(Key('space_card_menu_${space.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('改名'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('node_name_field')), '起居間');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    expect(find.text('起居間'), findsOneWidget);
    expect(find.text('客廳'), findsNothing);
    final QueryRow row = await db
        .customSelect(
          'SELECT name FROM nodes WHERE id = ?',
          variables: [Variable.withString(space.id)],
        )
        .getSingle();
    expect(row.read<String>('name'), '起居間');
  });

  testWidgets('刪除無物品的空間 → 確認（危險色、預設焦點在取消）→ 卡片消失', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final Node space = await seedSpace(db, '客廳');
    await pumpApp(tester, db: db);
    await openSpacesTab(tester);

    await openDeleteDialog(tester, space);
    expect(find.byKey(const Key('delete_node_dialog')), findsOneWidget);
    // 說明含「可於 30 天內從最近刪除還原」。
    expect(find.textContaining('30 天'), findsWidgets);

    // m3：破壞性按鈕為危險色、預設焦點落在取消。
    final BuildContext dialogContext = tester.element(
      find.byKey(const Key('delete_node_dialog')),
    );
    final ColorScheme colors = Theme.of(dialogContext).colorScheme;
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('delete_confirm')))
          .style
          ?.backgroundColor
          ?.resolve(const <WidgetState>{}),
      colors.error,
    );
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('delete_cancel')))
          .autofocus,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('delete_confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(Key('space_card_${space.id}')), findsNothing);
    // 破壞性成功訊息以 SnackBar 呈現。
    expect(find.textContaining('已刪除'), findsWidgets);

    final QueryRow row = await db
        .customSelect(
          'SELECT deleted_at FROM nodes WHERE id = ?',
          variables: [Variable.withString(space.id)],
        )
        .getSingle();
    expect(row.readNullable<int>('deleted_at'), isNotNull);

    await flushSnackBarTimer(tester);
  });

  group('刪除含物品的空間', () {
    testWidgets('「內容一併移至最近刪除」（危險色）→ 物品同批軟刪除', (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final Seeded seeded = await seedSpacesWithItems(db);
      await pumpApp(tester, db: db);
      await openSpacesTab(tester);

      // 卡片統計：2 件物品 · 1 個容器。
      expect(find.text('2 件物品 · 1 個容器'), findsOneWidget);

      await openDeleteDialog(tester, seeded.spaceA);
      expect(find.text('內容一併移至最近刪除'), findsOneWidget);
      expect(find.text('先搬到其他位置'), findsOneWidget);

      // m3：「內容一併移至最近刪除」為危險色。
      final BuildContext dialogContext = tester.element(
        find.byKey(const Key('delete_node_dialog')),
      );
      final ColorScheme colors = Theme.of(dialogContext).colorScheme;
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('delete_with_items')))
            .style
            ?.foregroundColor
            ?.resolve(const <WidgetState>{}),
        colors.error,
      );
      // 預設焦點落在取消。
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('delete_cancel')))
            .autofocus,
        isTrue,
      );

      await tester.tap(find.byKey(const Key('delete_with_items')));
      await tester.pumpAndSettle();

      expect(find.byKey(Key('space_card_${seeded.spaceA.id}')), findsNothing);

      // 2 件物品 deleted_at 已設且 delete_batch_id 相同。
      final List<QueryRow> itemRows = await db
          .customSelect('SELECT deleted_at, delete_batch_id FROM items')
          .get();
      expect(itemRows, hasLength(2));
      for (final QueryRow row in itemRows) {
        expect(row.readNullable<int>('deleted_at'), isNotNull);
        expect(row.readNullable<String>('delete_batch_id'), isNotNull);
      }
      expect(
        itemRows[0].readNullable<String>('delete_batch_id'),
        itemRows[1].readNullable<String>('delete_batch_id'),
      );
      // 原空間已軟刪除；另一空間不受影響。
      final List<QueryRow> nodeRows = await db
          .customSelect(
            'SELECT id, deleted_at FROM nodes WHERE node_type = \'SPACE\'',
          )
          .get();
      final Map<String, int?> deletedByNode = <String, int?>{
        for (final QueryRow row in nodeRows)
          row.read<String>('id'): row.readNullable<int>('deleted_at'),
      };
      expect(
        deletedByNode[seeded.spaceA.id] != null,
        isTrue,
        reason: '原空間應已軟刪除',
      );
      expect(deletedByNode[seeded.spaceB.id], isNull, reason: '另一空間不受影響');

      await flushSnackBarTimer(tester);
    });

    testWidgets('「先搬到其他位置」→ 選另一空間 → 物品仍作用中且搬到目標', (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final Seeded seeded = await seedSpacesWithItems(db);
      await pumpApp(tester, db: db);
      await openSpacesTab(tester);

      await openDeleteDialog(tester, seeded.spaceA);
      await tester.tap(find.byKey(const Key('delete_move_items_away')));
      await tester.pumpAndSettle();

      // picker 開啟：只列 書房（客廳子樹被排除）。
      expect(find.byKey(const Key('node_picker_sheet')), findsOneWidget);
      expect(
        find.byKey(Key('node_picker_option_${seeded.spaceB.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('node_picker_option_${seeded.spaceA.id}')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(Key('node_picker_option_${seeded.spaceB.id}')),
      );
      await tester.pumpAndSettle();

      // 物品搬到 書房 且仍為作用中。
      final List<QueryRow> itemRows = await db
          .customSelect('SELECT node_id, deleted_at FROM items')
          .get();
      expect(itemRows, hasLength(2));
      for (final QueryRow row in itemRows) {
        expect(row.read<String>('node_id'), seeded.spaceB.id);
        expect(row.readNullable<int>('deleted_at'), isNull);
      }
      // 原空間已軟刪除，卡片消失。
      final QueryRow spaceRow = await db
          .customSelect(
            'SELECT deleted_at FROM nodes WHERE id = ?',
            variables: [Variable.withString(seeded.spaceA.id)],
          )
          .getSingle();
      expect(spaceRow.readNullable<int>('deleted_at'), isNotNull);
      expect(find.byKey(Key('space_card_${seeded.spaceA.id}')), findsNothing);

      await flushSnackBarTimer(tester);
    });

    testWidgets('picker 取消 → 空間與物品皆不變', (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final Seeded seeded = await seedSpacesWithItems(db);
      await pumpApp(tester, db: db);
      await openSpacesTab(tester);

      await openDeleteDialog(tester, seeded.spaceA);
      await tester.tap(find.byKey(const Key('delete_move_items_away')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('node_picker_cancel')));
      await tester.pumpAndSettle();

      // 原空間仍為作用中且卡片還在。
      final QueryRow spaceRow = await db
          .customSelect(
            'SELECT deleted_at FROM nodes WHERE id = ?',
            variables: [Variable.withString(seeded.spaceA.id)],
          )
          .getSingle();
      expect(spaceRow.readNullable<int>('deleted_at'), isNull);
      expect(find.byKey(Key('space_card_${seeded.spaceA.id}')), findsOneWidget);

      // 物品仍放在原容器且作用中。
      final List<QueryRow> itemRows = await db
          .customSelect('SELECT node_id, deleted_at FROM items')
          .get();
      expect(itemRows, hasLength(2));
      for (final QueryRow row in itemRows) {
        expect(row.read<String>('node_id'), seeded.box.id);
        expect(row.readNullable<int>('deleted_at'), isNull);
      }
    });

    testWidgets('moveItemsAway 失敗 → 不刪除、空間與物品皆不變、顯示失敗 SnackBar', (
      WidgetTester tester,
    ) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final Seeded seeded = await seedSpacesWithItems(db);
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          nodeRepositoryProvider.overrideWithValue(
            MoveAwayFailingNodeRepository(DriftNodeRepository(db)),
          ),
        ],
      );
      await openSpacesTab(tester);

      await openDeleteDialog(tester, seeded.spaceA);
      await tester.tap(find.byKey(const Key('delete_move_items_away')));
      await tester.pumpAndSettle();

      // m2：動作失敗經 FlutterError.reportError 上報；widget 測試環境會把
      // 未預期錯誤記為失敗，故在觸發搬移前安裝收集器。
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      await tester.tap(
        find.byKey(Key('node_picker_option_${seeded.spaceB.id}')),
      );
      await tester.pumpAndSettle();

      // 失敗 SnackBar 顯示 nodeActionErrorMessage 的訊息。
      expect(find.text('測試用：搬出物品被拒絕'), findsOneWidget);
      // m2：沒有監聽者時錯誤仍上報。
      expect(reported, hasLength(1));
      expect(reported.single.library, 'node_actions');

      // 原空間未刪除（卡片還在、deleted_at 為 null）。
      expect(find.byKey(Key('space_card_${seeded.spaceA.id}')), findsOneWidget);
      final QueryRow spaceRow = await db
          .customSelect(
            'SELECT deleted_at FROM nodes WHERE id = ?',
            variables: [Variable.withString(seeded.spaceA.id)],
          )
          .getSingle();
      expect(spaceRow.readNullable<int>('deleted_at'), isNull);

      // 物品仍在原容器且作用中。
      final List<QueryRow> itemRows = await db
          .customSelect('SELECT node_id, deleted_at FROM items')
          .get();
      expect(itemRows, hasLength(2));
      for (final QueryRow row in itemRows) {
        expect(row.read<String>('node_id'), seeded.box.id);
        expect(row.readNullable<int>('deleted_at'), isNull);
      }

      await flushSnackBarTimer(tester);
    });
  });

  testWidgets(
    'move_node_sheet：picker 不列自己與子孫；搬移後 parent_id 與 material_path 更新',
    (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final DriftNodeRepository repo = DriftNodeRepository(db);
      final Node spaceA = await repo.createSpace('客廳', TemplateType.custom);
      final Node spaceC = await repo.createSpace('書房', TemplateType.custom);
      final Node boxB = await repo.createContainer(
        spaceA.id,
        '搬家紙箱',
        TemplateType.movingBox,
      );
      final Node innerD = await repo.createContainer(
        boxB.id,
        '內盒',
        TemplateType.movingBox,
      );

      final GoRouter router = GoRouter(
        routes: <RouteBase>[
          GoRoute(
            path: '/',
            builder: (BuildContext context, GoRouterState state) => Scaffold(
              body: Center(
                child: FilledButton(
                  key: const Key('open_move_sheet'),
                  onPressed: () => showMoveNodeSheet(context, boxB.id),
                  child: const Text('搬移容器'),
                ),
              ),
            ),
          ),
        ],
      );
      await pumpApp(tester, db: db, router: router);

      await tester.tap(find.byKey(const Key('open_move_sheet')));
      await tester.pumpAndSettle();

      // picker 開啟：不列自己（搬家紙箱）與其子容器（內盒）。
      expect(find.byKey(const Key('node_picker_sheet')), findsOneWidget);
      expect(find.text('搬家紙箱'), findsNothing);
      expect(find.text('內盒'), findsNothing);
      expect(
        find.byKey(Key('node_picker_option_${spaceA.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('node_picker_option_${spaceC.id}')),
        findsOneWidget,
      );

      // 選擇空間A（客廳）→ 搬移成功。
      await tester.tap(find.byKey(Key('node_picker_option_${spaceA.id}')));
      await tester.pumpAndSettle();

      final Node? moved = await repo.getNode(boxB.id);
      expect(moved, isNotNull);
      expect(moved!.parentId, spaceA.id);
      expect(moved.materialPath, '/${spaceA.id}/${boxB.id}/');
      final Node? movedDescendant = await repo.getNode(innerD.id);
      expect(movedDescendant, isNotNull);
      expect(
        movedDescendant!.materialPath,
        '/${spaceA.id}/${boxB.id}/${innerD.id}/',
      );
    },
  );
}
