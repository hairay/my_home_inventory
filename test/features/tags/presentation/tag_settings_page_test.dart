import 'dart:async';

import 'package:flutter/foundation.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';
import 'package:my_home_inventory/features/tags/data/tag_repository_providers.dart';
import 'package:my_home_inventory/features/tags/presentation/tag_settings_page.dart';

import '../../../helpers/fake_tag_repository.dart';
import '../../../helpers/fixed_clock.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';

typedef _Seeded = ({Item headlamp, Tag camping, Tag documents});

/// 書房 → 頭燈（帶標籤「露營用品」）；另一個標籤「證件」未附加任何物品。
Future<_Seeded> _seed(AppDatabase db) async {
  final FixedClock clock = FixedClock(kPumpAppDefaultTime);
  final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
  final DriftItemRepository items = DriftItemRepository(db, clock: clock);
  final DriftTagRepository tags = DriftTagRepository(db, clock: clock);
  final String spaceId = (await nodes.createSpace(
    '書房',
    TemplateType.custom,
  )).id;
  final Item headlamp = await items.createItem(nodeId: spaceId, name: '頭燈');
  final Tag camping = await tags.findOrCreateTag('露營用品');
  final Tag documents = await tags.findOrCreateTag('證件');
  await tags.attachTag(headlamp.id, camping.id);
  return (headlamp: headlamp, camping: camping, documents: documents);
}

/// 開啟標籤管理頁（從首頁 push `/settings/tags`）。
Future<void> openTagSettingsPage(WidgetTester tester) async {
  final BuildContext context = tester.element(find.byType(HomePage));
  unawaited(context.push('/settings/tags'));
  await tester.pumpAndSettle();
  expect(find.byType(TagSettingsPage), findsOneWidget);
}

/// 開啟 [tag] 的列選單並點選 [itemKey] 對應的項目。
Future<void> selectMenu(WidgetTester tester, Tag tag, Key itemKey) async {
  await tester.tap(find.byKey(Key('tag_menu_${tag.id}')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(itemKey));
  await tester.pumpAndSettle();
}

Future<void> flushSnackBarTimer(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

List<FlutterErrorDetails> _installErrorCollector() {
  final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
  final FlutterExceptionHandler? original = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    reported.add(details);
  };
  addTearDown(() => FlutterError.onError = original);
  return reported;
}

Future<void> _openRenameDialog(WidgetTester tester, Tag tag) async {
  await selectMenu(tester, tag, const Key('tag_menu_rename'));
  expect(find.byKey(const Key('node_name_dialog')), findsOneWidget);
}

void main() {
  testWidgets('清單顯示全部作用中標籤（依名稱排序）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _seed(db);

    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    expect(find.text('標籤管理'), findsOneWidget);
    // SQLite BINARY collation：'證件' 早於 '露營用品'。
    final Finder camping = find.text('露營用品');
    final Finder documents = find.text('證件');
    expect(camping, findsOneWidget);
    expect(documents, findsOneWidget);
    expect(
      tester.getTopLeft(documents).dy,
      lessThan(tester.getTopLeft(camping).dy),
    );
    expect(find.byKey(const Key('tag_settings_empty')), findsNothing);
  });

  testWidgets('空狀態：還沒有標籤', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    expect(find.byKey(const Key('tag_settings_empty')), findsOneWidget);
    expect(find.text('還沒有標籤'), findsOneWidget);
  });

  testWidgets('載入標籤失敗 → 顯示失敗文案（不崩潰）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        tagRepositoryProvider.overrideWithValue(
          DelegatingTagRepository(
            DriftTagRepository(db),
            watchActiveTagsOverride: () =>
                Stream<List<Tag>>.error(StateError('測試用：標籤載入失敗')),
          ),
        ),
      ],
    );
    await openTagSettingsPage(tester);

    expect(find.byKey(const Key('tag_settings_error')), findsOneWidget);
    expect(find.text('載入標籤失敗，請稍後再試'), findsOneWidget);
    expect(find.byKey(const Key('tag_settings_empty')), findsNothing);
    expect(find.byKey(const Key('tag_settings_list')), findsNothing);
  });

  testWidgets('改名 → 名稱更新，且 FTS 同步（新名稱搜得到、舊名稱搜不到）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final _Seeded seeded = await _seed(db);
    final DriftSearchRepository search = DriftSearchRepository(db);
    expect((await search.search('露營用品')).single.itemId, seeded.headlamp.id);

    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    await _openRenameDialog(tester, seeded.camping);
    // 預填現名。
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('node_name_field')))
          .controller
          ?.text,
      '露營用品',
    );
    await tester.enterText(find.byKey(const Key('node_name_field')), '戶外裝備');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    // 清單即時更新。
    expect(find.text('戶外裝備'), findsOneWidget);
    expect(find.text('露營用品'), findsNothing);
    final Tag? tag = await (db.select(
      db.tags,
    )..where((tbl) => tbl.id.equals(seeded.camping.id))).getSingleOrNull();
    expect(tag!.name, '戶外裝備');
    // FTS 同步。
    expect((await search.search('戶外裝備')).single.itemId, seeded.headlamp.id);
    expect(await search.search('露營用品'), isEmpty);
  });

  testWidgets('改名對話框：空白名稱不可確認；取消不變更', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final _Seeded seeded = await _seed(db);

    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    await _openRenameDialog(tester, seeded.camping);
    await tester.enterText(find.byKey(const Key('node_name_field')), '   ');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('node_name_dialog')), findsOneWidget);
    expect(find.text('名稱不得為空白'), findsOneWidget);

    await tester.tap(find.byKey(const Key('node_name_cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('node_name_dialog')), findsNothing);
    expect(find.text('露營用品'), findsOneWidget);
  });

  testWidgets('改名為已存在的名稱 → 失敗 SnackBar「同名標籤已存在」、名稱不變', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final _Seeded seeded = await _seed(db);
    final List<FlutterErrorDetails> reported = _installErrorCollector();

    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    await _openRenameDialog(tester, seeded.camping);
    await tester.enterText(find.byKey(const Key('node_name_field')), '證件');
    await tester.tap(find.byKey(const Key('node_name_confirm')));
    await tester.pumpAndSettle();

    expect(find.text('同名標籤已存在'), findsOneWidget);
    expect(find.text('露營用品'), findsOneWidget);
    expect(reported, hasLength(1));
    expect(reported.single.library, 'tag_management');

    await flushSnackBarTimer(tester);
  });

  testWidgets('刪除確認（說明不會刪除物品、危險色、取消 autofocus）→ 取消不變', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final _Seeded seeded = await _seed(db);

    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    await selectMenu(tester, seeded.camping, const Key('tag_menu_delete'));
    expect(find.byKey(const Key('tag_delete_dialog')), findsOneWidget);
    expect(find.text('刪除標籤「露營用品」？'), findsOneWidget);
    expect(find.textContaining('刪除標籤不會刪除物品'), findsOneWidget);
    final BuildContext dialogContext = tester.element(
      find.byKey(const Key('tag_delete_dialog')),
    );
    final ColorScheme colors = Theme.of(dialogContext).colorScheme;
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('tag_delete_confirm')))
          .style
          ?.backgroundColor
          ?.resolve(const <WidgetState>{}),
      colors.error,
    );
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('tag_delete_cancel')))
          .autofocus,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('tag_delete_cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tag_delete_dialog')), findsNothing);
    expect(find.text('露營用品'), findsOneWidget);
    final Tag? tag = await (db.select(
      db.tags,
    )..where((tbl) => tbl.id.equals(seeded.camping.id))).getSingleOrNull();
    expect(tag!.deletedAt, isNull);
  });

  testWidgets('刪除 → 標籤自清單消失；FTS 排除、item_tags 列保留、物品仍在', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final _Seeded seeded = await _seed(db);
    final DriftSearchRepository search = DriftSearchRepository(db);
    expect((await search.search('露營用品')).single.itemId, seeded.headlamp.id);

    await pumpApp(tester, db: db);
    await openTagSettingsPage(tester);

    await selectMenu(tester, seeded.camping, const Key('tag_menu_delete'));
    await tester.tap(find.byKey(const Key('tag_delete_confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tag_delete_dialog')), findsNothing);
    expect(find.text('露營用品'), findsNothing);
    expect(find.byKey(Key('tag_tile_${seeded.camping.id}')), findsNothing);
    expect(find.byKey(Key('tag_tile_${seeded.documents.id}')), findsOneWidget);
    // 標籤已軟刪除。
    final Tag? tag = await (db.select(
      db.tags,
    )..where((tbl) => tbl.id.equals(seeded.camping.id))).getSingleOrNull();
    expect(tag!.deletedAt, isNotNull);
    // FTS 排除。
    expect(await search.search('露營用品'), isEmpty);
    // item_tags 列保留。
    final List<ItemTag> links = await (db.select(
      db.itemTags,
    )..where((tbl) => tbl.itemId.equals(seeded.headlamp.id))).get();
    expect(links, hasLength(1));
    expect(links.single.tagId, seeded.camping.id);
    // 物品仍在，且仍以品名搜得到。
    final Item? item = await (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(seeded.headlamp.id))).getSingleOrNull();
    expect(item, isNotNull);
    expect(item!.deletedAt, isNull);
    expect((await search.search('頭燈')).single.itemId, seeded.headlamp.id);
  });
}
