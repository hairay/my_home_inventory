import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/interfaces/preferences_store.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/settings/presentation/reminder_settings_page.dart';

import '../../../helpers/fake_item_repository.dart';
import '../../../helpers/fake_notification_service.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/throwing_preferences_store.dart';

/// 載入正常（轉發 mock 偏好）、**儲存一律拋錯**的假偏好儲存：模擬
/// 「開關切換時持久化失敗」情境（頁面 `_persistSettings` 的失敗處理）。
final class _FailingSaveStore implements PreferencesStore {
  _FailingSaveStore(this._inner);

  final PreferencesStore _inner;

  @override
  Future<FieldVisibility> loadFieldVisibility() => _inner.loadFieldVisibility();

  @override
  Future<void> saveFieldVisibility(FieldVisibility v) =>
      _inner.saveFieldVisibility(v);

  @override
  Future<ViewMode> loadViewMode() => _inner.loadViewMode();

  @override
  Future<void> saveViewMode(ViewMode v) => _inner.saveViewMode(v);

  @override
  Future<SortMode> loadSortMode() => _inner.loadSortMode();

  @override
  Future<void> saveSortMode(SortMode m) => _inner.saveSortMode(m);

  @override
  Future<ReminderSettings> loadReminderSettings() =>
      _inner.loadReminderSettings();

  @override
  Future<void> saveReminderSettings(ReminderSettings s) async {
    throw StateError('模擬磁碟寫入失敗');
  }

  @override
  Future<DateTime?> loadLastBackupAt() => _inner.loadLastBackupAt();

  @override
  Future<void> saveLastBackupAt(DateTime? timestamp) async {
    throw StateError('模擬磁碟寫入失敗');
  }
}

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

/// 以 [_kSavedSettings]（或無偏好）與假通知服務建構 App 並開啟頁面。
///
/// 固定時鐘為 pumpApp 預設的 2026-01-15 08:30 UTC；設定 21:45 → 下次
/// 提醒為 2026/01/15 21:45（`nextFireTime` 保留 UTC 旗標，斷言不依賴
/// 執行環境時區）。
Future<FakeNotificationService> _pumpAndOpen(
  WidgetTester tester,
  AppDatabase db, {
  Map<String, Object> preferences = _kSavedSettings,
  FakeNotificationService? notifications,
}) async {
  final FakeNotificationService effectiveNotifications =
      notifications ?? FakeNotificationService();
  // 物品 repository 以假件覆寫：排程器需消費兩個 drift live query
  // stream 的首次 emission，FakeAsync 環境下真實 drift stream 的初始
  // 載入不可靠（真機／純 Dart 測試無此問題）；假件的 stream 於訂閱時
  // 立即發射，讓啟動與設定變更的排程在測試內確定性地完成。
  await pumpApp(
    tester,
    db: db,
    preferences: preferences,
    notifications: effectiveNotifications,
    overrides: <Override>[
      itemRepositoryProvider.overrideWithValue(FakeItemRepository()),
    ],
  );
  await _openPage(tester);
  return effectiveNotifications;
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
  testWidgets('載入現值：開關為開、顯示每日 HH:mm 與下次提醒時間', (WidgetTester tester) async {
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
    // 下次提醒時間：時鐘 2026-01-15 08:30（UTC）、設定 21:45 → 今天 21:45。
    expect(find.text('下次提醒'), findsOneWidget);
    expect(find.text('2026/01/15 21:45'), findsOneWidget);
    expect(find.byKey(const Key('reminder_note')), findsOneWidget);
    // 說明為使用者語言（不含開發代號）。
    expect(find.textContaining('P2-7'), findsNothing);
    expect(find.textContaining('重開機'), findsOneWidget);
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

  testWidgets('載入已關閉的設定：顯示已關閉、時間與下次提醒不可選', (WidgetTester tester) async {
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
    expect(find.text('已關閉'), findsNWidgets(2));
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('reminder_time_tile')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('reminder_next_fire_tile')))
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
    expect(find.text('已關閉'), findsNWidgets(2));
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

  testWidgets('時間選擇即時持久化，且下次提醒時間隨之更新', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await _pumpAndOpen(tester, db);

    await _pickTime(tester, '07', '15');

    expect(find.text('07:15'), findsOneWidget);
    expect(find.text('每日 07:15 推送到期彙整'), findsOneWidget);
    // 時鐘 08:30 已過 07:15 → 下次提醒為明天（2026/01/16）07:15。
    expect(find.text('2026/01/16 07:15'), findsOneWidget);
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
    // 啟動提醒同步讀取設定失敗會經 FlutterError.reportError 上報
    // （library reminder_sync，不靜默）；widget 測試需攔截收集，否則
    // 框架將其視為未預期錯誤。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);
    await pumpApp(tester, db: db, preferencesStore: ThrowingPreferencesStore());
    await _openPage(tester);

    expect(find.byKey(const Key('reminder_error')), findsOneWidget);
    expect(find.text('載入提醒設定失敗，請返回後再試'), findsOneWidget);
    expect(find.byKey(const Key('reminder_enabled_switch')), findsNothing);
    // 啟動提醒同步略過：讀取設定失敗已上報（library reminder_sync）。
    expect(
      reported.where(
        (FlutterErrorDetails details) => details.library == 'reminder_sync',
      ),
      hasLength(1),
    );
  });

  group('開啟提醒的權限流程（經 scheduler 的 requestPermission）', () {
    testWidgets('從關閉切到開啟：requestPermission 被呼叫、儲存並重排排程', (
      WidgetTester tester,
    ) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final FakeNotificationService notifications = FakeNotificationService()
        ..permissionGranted = true;
      await _pumpAndOpen(
        tester,
        db,
        preferences: const <String, Object>{'settings.reminder.enabled': false},
        notifications: notifications,
      );

      await tester.tap(find.byKey(const Key('reminder_enabled_switch')));
      await tester.pumpAndSettle();

      // 權限只請求一次（此情境初始為關閉：啟動流程不請求）。
      expect(notifications.permissionRequests, 1);
      // 設定已儲存。
      expect(
        await _loadPersisted(),
        equals(const ReminderSettings(enabled: true, hour: 8, minute: 0)),
      );
      // 設定變更經 App 層監聽觸發重排：啟動時（關閉）cancelAll、開啟後 schedule。
      expect(notifications.cancelAllCalls, 1);
      expect(notifications.scheduleCalls, 1);
      // 授權成功：不顯示說明 SnackBar。
      expect(
        find.byKey(const Key('reminder_permission_denied_snackbar')),
        findsNothing,
      );
    });

    testWidgets('權限被拒絕：仍儲存設定並排程，顯示系統設定指引 SnackBar', (
      WidgetTester tester,
    ) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final FakeNotificationService notifications = FakeNotificationService()
        ..permissionGranted = false;
      await _pumpAndOpen(
        tester,
        db,
        preferences: const <String, Object>{'settings.reminder.enabled': false},
        notifications: notifications,
      );

      await tester.tap(find.byKey(const Key('reminder_enabled_switch')));
      await tester.pumpAndSettle();

      expect(notifications.permissionRequests, 1);
      // 仍允許儲存設定（設定頁契約）。
      expect(
        await _loadPersisted(),
        equals(const ReminderSettings(enabled: true, hour: 8, minute: 0)),
      );
      expect(notifications.scheduleCalls, 1);
      // 拒絕 → SnackBar 說明如何在系統設定開啟。
      expect(
        find.byKey(const Key('reminder_permission_denied_snackbar')),
        findsOneWidget,
      );
      expect(find.textContaining('系統設定'), findsOneWidget);

      await _flushSnackBarTimer(tester);
    });

    testWidgets('關閉提醒：不請求權限，僅取消既有排程', (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final FakeNotificationService notifications = await _pumpAndOpen(
        tester,
        db,
      );
      // 啟動流程（已啟用）會請求一次權限並排程一次。
      expect(notifications.permissionRequests, 1);
      expect(notifications.scheduleCalls, 1);

      await tester.tap(find.byKey(const Key('reminder_enabled_switch')));
      await tester.pumpAndSettle();

      // 關閉不請求權限。
      expect(notifications.permissionRequests, 1);
      expect(notifications.cancelAllCalls, 1);
      expect(notifications.scheduleCalls, 1);
      expect(
        await _loadPersisted(),
        equals(const ReminderSettings(enabled: false, hour: 21, minute: 45)),
      );
    });

    testWidgets('開關切換的持久化失敗 → 失敗 SnackBar＋上報 reminder_sync，不上拋崩潰', (
      WidgetTester tester,
    ) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);
      final FakeNotificationService notifications = FakeNotificationService();
      await pumpApp(
        tester,
        db: db,
        preferencesStore: _FailingSaveStore(
          SharedPreferencesStore(await SharedPreferences.getInstance()),
        ),
        notifications: notifications,
        overrides: <Override>[
          itemRepositoryProvider.overrideWithValue(FakeItemRepository()),
        ],
      );
      await _openPage(tester);

      // 切換開關：set() 的持久化拋錯 → 頁面捕捉並提示，不讓例外上拋。
      await tester.tap(find.byKey(const Key('reminder_enabled_switch')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('reminder_save_failed_snackbar')),
        findsOneWidget,
      );
      expect(find.text('儲存提醒設定失敗，請再試一次'), findsOneWidget);
      expect(
        reported.where(
          (FlutterErrorDetails details) => details.library == 'reminder_sync',
        ),
        hasLength(1),
      );

      await _flushSnackBarTimer(tester);
    });
  });
}

/// SnackBar 的自動消失 timer 在 FakeAsync zone 中會使 pumpAndSettle 卡住；
/// 以固定步進 pump 推進逾時時間讓其消失。
Future<void> _flushSnackBarTimer(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}
