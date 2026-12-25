import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/settings/presentation/reminder_settings_page.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/throwing_preferences_store.dart';

const Map<String, Object> _kSavedSettings = <String, Object>{
  'settings.reminder.enabled': true,
  'settings.reminder.hour': 21,
  'settings.reminder.minute': 45,
};

/// 開啟到期提醒頁（從首頁 push `/settings/reminders`；頁面的時間選擇器
/// 固定 24 小時制，不依賴裝置設定）。
Future<void> _openPage(WidgetTester tester) async {
  final BuildContext context = tester.element(find.byType(HomePage));
  unawaited(context.push('/settings/reminders'));
  await tester.pumpAndSettle();
  expect(find.byType(ReminderSettingsPage), findsOneWidget);
}

/// 以 [_kSavedSettings]（或無偏好）建構 App 並開啟頁面。
Future<void> _pumpAndOpen(
  WidgetTester tester,
  AppDatabase db, {
  Map<String, Object> preferences = _kSavedSettings,
}) async {
  await pumpApp(tester, db: db, preferences: preferences);
  await _openPage(tester);
}

/// 目前持久化的提醒設定（經 mock 偏好的 store 重新載入）。
Future<ReminderSettings> _loadPersisted() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return SharedPreferencesStore(prefs).loadReminderSettings();
}

/// 開啟時間選擇器、切到文字輸入模式並輸入 [hour]:[minute] 後按「確定」。
Future<void> _pickTime(WidgetTester tester, String hour, String minute) async {
  await tester.tap(find.byKey(const Key('reminder_time_tile')));
  await tester.pumpAndSettle();
  expect(find.byType(TimePickerDialog), findsOneWidget);
  // 24 小時制：沒有上午／下午切換。
  expect(find.textContaining('AM'), findsNothing);
  expect(find.textContaining('PM'), findsNothing);

  // 預設為錶面（dial）模式；切換為文字輸入模式。
  await tester.tap(find.byIcon(Icons.keyboard_outlined));
  await tester.pumpAndSettle();
  final Finder fields = find.byType(TextFormField);
  expect(fields, findsNWidgets(2));
  await tester.enterText(fields.first, hour);
  await tester.enterText(fields.last, minute);
  await tester.pumpAndSettle();

  await tester.tap(find.text('確定'));
  await tester.pumpAndSettle();
  expect(find.byType(TimePickerDialog), findsNothing);
}

void main() {
  testWidgets('載入現值：開關為開、顯示每日 HH:mm 與 P2-7 生效說明', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);

    final Finder switchTile = find.byKey(const Key('reminder_enabled_switch'));
    expect(switchTile, findsOneWidget);
    expect(tester.widget<SwitchListTile>(switchTile).value, isTrue);
    expect(find.text('每日 21:45 推送到期彙整'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('reminder_time_tile')))
          .enabled,
      isTrue,
    );
    expect(find.byKey(const Key('reminder_note')), findsOneWidget);
    expect(find.textContaining('P2-7 生效'), findsOneWidget);
  });

  testWidgets('載入預設值：每日 08:00、開啟', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db, preferences: const <String, Object>{});

    expect(find.text('每日 08:00 推送到期彙整'), findsOneWidget);
    expect(find.text('08:00'), findsOneWidget);
    expect(
      await _loadPersisted(),
      equals(const ReminderSettings(enabled: true, hour: 8, minute: 0)),
    );
  });

  testWidgets('載入已關閉的設定：顯示已關閉、時間不可選', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(
      tester,
      db,
      preferences: const <String, Object>{'settings.reminder.enabled': false},
    );

    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('reminder_enabled_switch')),
          )
          .value,
      isFalse,
    );
    expect(find.text('已關閉'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('reminder_time_tile')))
          .enabled,
      isFalse,
    );
  });

  testWidgets('開關切換即時持久化；關閉後時間不可選，重新開啟沿用原設定', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);

    // 關閉。
    await tester.tap(find.byKey(const Key('reminder_enabled_switch')));
    await tester.pumpAndSettle();
    expect(find.text('已關閉'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('reminder_time_tile')))
          .enabled,
      isFalse,
    );
    expect(
      await _loadPersisted(),
      equals(const ReminderSettings(enabled: false, hour: 21, minute: 45)),
    );

    // 重新開啟：時間設定沿用。
    await tester.tap(find.byKey(const Key('reminder_enabled_switch')));
    await tester.pumpAndSettle();
    expect(find.text('每日 21:45 推送到期彙整'), findsOneWidget);
    expect(
      await _loadPersisted(),
      equals(const ReminderSettings(enabled: true, hour: 21, minute: 45)),
    );
  });

  testWidgets('時間選擇即時持久化（以 mock 偏好驗證）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);

    await _pickTime(tester, '07', '15');

    expect(find.text('07:15'), findsOneWidget);
    expect(find.text('每日 07:15 推送到期彙整'), findsOneWidget);
    expect(
      await _loadPersisted(),
      equals(const ReminderSettings(enabled: true, hour: 7, minute: 15)),
    );
    // 偏好鍵值確實寫入 mock 儲存。
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('settings.reminder.hour'), 7);
    expect(prefs.getInt('settings.reminder.minute'), 15);
    expect(prefs.getBool('settings.reminder.enabled'), isTrue);
  });

  testWidgets('輸入 00:00 與 23:59 等邊界時間皆可保存', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);

    await _pickTime(tester, '00', '00');
    expect(find.text('00:00'), findsOneWidget);
    await _pickTime(tester, '23', '59');
    expect(find.text('23:59'), findsOneWidget);
    expect(
      await _loadPersisted(),
      equals(const ReminderSettings(enabled: true, hour: 23, minute: 59)),
    );
  });

  testWidgets('時間選擇器取消 → 設定不變', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);

    await tester.tap(find.byKey(const Key('reminder_time_tile')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.byType(TimePickerDialog), findsNothing);
    expect(find.text('21:45'), findsOneWidget);
    expect(
      await _loadPersisted(),
      equals(const ReminderSettings(enabled: true, hour: 21, minute: 45)),
    );
  });

  testWidgets('設定頁摘要與本頁同源：`reminderSettingsProvider` 讀到同一份值', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);
    final BuildContext context = tester.element(
      find.byKey(const Key('reminder_enabled_switch')),
    );
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    expect(
      container.read(reminderSettingsProvider).requireValue,
      equals(const ReminderSettings(enabled: true, hour: 21, minute: 45)),
    );

    await _pickTime(tester, '06', '30');

    expect(
      container.read(reminderSettingsProvider).requireValue,
      equals(const ReminderSettings(enabled: true, hour: 6, minute: 30)),
    );
  });

  testWidgets('載入提醒設定失敗 → 顯示失敗文案（不崩潰）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db, preferencesStore: ThrowingPreferencesStore());
    await _openPage(tester);

    expect(find.byKey(const Key('reminder_error')), findsOneWidget);
    expect(find.text('載入提醒設定失敗，請返回後再試'), findsOneWidget);
    expect(find.byKey(const Key('reminder_enabled_switch')), findsNothing);
  });
}
