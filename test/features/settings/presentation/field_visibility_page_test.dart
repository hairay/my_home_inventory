import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/core/widgets/field_visibility_sheet.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/throwing_preferences_store.dart';

/// 開啟欄位顯示頁（從首頁 push `/settings/fields`）。
Future<void> openFieldVisibilityPage(WidgetTester tester) async {
  final BuildContext context = tester.element(find.byType(HomePage));
  unawaited(context.push('/settings/fields'));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('field_visibility_page')), findsOneWidget);
}

/// 目前持久化的欄位顯示偏好（經 mock 偏好的 store 重新載入）。
Future<FieldVisibility> _loadPersisted() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return SharedPreferencesStore(prefs).loadFieldVisibility();
}

Finder _switchOf(FieldKey key) =>
    find.byKey(Key('field_visibility_switch_${key.name}'));

void main() {
  testWidgets('顯示 10 個欄位開關（預設全開），並說明關閉不刪除已存值', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openFieldVisibilityPage(tester);

    expect(find.byKey(const Key('field_visibility_list')), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNWidgets(FieldKey.values.length));
    for (final FieldKey key in FieldKey.values) {
      expect(_switchOf(key), findsOneWidget, reason: '${key.name} 應有一個開關');
      expect(
        tester.widget<SwitchListTile>(_switchOf(key)).value,
        isTrue,
        reason: '${key.name} 預設應顯示',
      );
    }
    expect(find.text('保固期'), findsOneWidget);
    expect(find.text('標籤'), findsOneWidget);
    expect(find.textContaining('已儲存的值會保留'), findsOneWidget);
  });

  testWidgets('載入已保存的偏好：關閉的欄位開關為 off', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(
      tester,
      db: db,
      preferences: <String, Object>{
        'settings.field_visibility': '{"notes": false, "price": false}',
      },
    );
    await openFieldVisibilityPage(tester);

    expect(
      tester.widget<SwitchListTile>(_switchOf(FieldKey.notes)).value,
      isFalse,
    );
    expect(
      tester.widget<SwitchListTile>(_switchOf(FieldKey.price)).value,
      isFalse,
    );
    expect(
      tester.widget<SwitchListTile>(_switchOf(FieldKey.warrantyDate)).value,
      isTrue,
    );
  });

  testWidgets('切換開關即時持久化，且與物品詳情頁的 sheet 同源（TC-UI-01）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openFieldVisibilityPage(tester);

    // 關閉「保固期」開關。
    await tester.tap(_switchOf(FieldKey.warrantyDate));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(_switchOf(FieldKey.warrantyDate)).value,
      isFalse,
    );
    // 已持久化至偏好，其他欄位不受影響。
    final FieldVisibility persisted = await _loadPersisted();
    expect(persisted.visible(FieldKey.warrantyDate), isFalse);
    expect(persisted.visible(FieldKey.notes), isTrue);

    // 同源：物品詳情頁的 sheet 讀同一個 fieldVisibilityProvider，開關同樣為 off。
    final BuildContext context = tester.element(
      find.byKey(const Key('field_visibility_page')),
    );
    unawaited(showFieldVisibilitySheet(context));
    await tester.pumpAndSettle();
    final Finder sheetSwitch = find.descendant(
      of: find.byKey(const Key('field_visibility_sheet')),
      matching: _switchOf(FieldKey.warrantyDate),
    );
    expect(sheetSwitch, findsOneWidget);
    expect(tester.widget<SwitchListTile>(sheetSwitch).value, isFalse);

    // 於 sheet 內重新開啟 → 頁面與偏好跟著更新（同一份狀態）。
    await tester.tap(sheetSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(sheetSwitch).value, isTrue);
    expect((await _loadPersisted()).visible(FieldKey.warrantyDate), isTrue);
    await tester.tap(find.byKey(const Key('field_visibility_close')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(_switchOf(FieldKey.warrantyDate)).value,
      isTrue,
    );
  });

  testWidgets('設定頁摘要與本頁同源：關閉數隨開關更新', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openFieldVisibilityPage(tester);
    final BuildContext context = tester.element(
      find.byKey(const Key('field_visibility_page')),
    );

    await tester.tap(_switchOf(FieldKey.notes));
    await tester.pumpAndSettle();

    final FieldVisibility current = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(fieldVisibilityProvider).requireValue;
    expect(
      FieldKey.values.where((FieldKey key) => !current.visible(key)).length,
      1,
    );
  });

  testWidgets('載入偏好失敗 → 顯示失敗文案（不崩潰）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    // 啟動提醒同步讀取偏好失敗會經 FlutterError.reportError 上報
    // （library reminder_sync，不靜默）；widget 測試需攔截收集。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);
    await pumpApp(tester, db: db, preferencesStore: ThrowingPreferencesStore());
    await openFieldVisibilityPage(tester);

    expect(find.byKey(const Key('field_visibility_error')), findsOneWidget);
    expect(find.text('載入偏好失敗，請稍後再試'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    // 啟動提醒同步的讀取失敗已上報（不靜默）。
    expect(
      reported.where(
        (FlutterErrorDetails details) => details.library == 'reminder_sync',
      ),
      hasLength(1),
    );
  });
}
