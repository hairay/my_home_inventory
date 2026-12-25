import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/app/app.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/interfaces/preferences_store.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart'
    show mediaBaseDirectoryProvider;

import 'fake_notification_service.dart';
import 'fixed_clock.dart';
import 'test_database.dart' show deleteTempDirectory;

/// 測試用預設固定時間（2026-01-15 08:30 UTC）。
final DateTime kPumpAppDefaultTime = DateTime.utc(2026, 1, 15, 8, 30);

/// 以 in-memory 資料庫與 mock 偏好值建構 App 環境並 pump。
///
/// * [db]：必填；通常為 `createTestDatabase()` 的 in-memory 資料庫。
/// * [clock]：注入 [clockProvider]；未提供時用固定時間
///   [kPumpAppDefaultTime]。可傳入 `MutableClock` 模擬 App 存活期間
///   推進時間（跨午夜回前景）。
/// * [preferences]：經 `SharedPreferences.setMockInitialValues` 餵給
///   [SharedPreferencesStore]。
/// * [router]：未提供時使用 `routerProvider` 的真實路由。
/// * [preferencesStore]：覆寫 `preferencesStoreProvider` 的偏好儲存實作
///   （預設為以 [preferences] 餵入的 [SharedPreferencesStore]；供驗證
///   偏好載入失敗等情境）。
/// * [notifications]：覆寫 `notificationServiceProvider`（預設一律以
///   [FakeNotificationService] 假實作覆寫：App 啟動／回前景／設定變更
///   都會觸發提醒同步，測試不得觸碰 flutter_local_notifications 的
///   platform channel）。需驗證通知行為的測試傳入自建的假件取得其
///   記錄；因 Riverpod 禁止同一 provider 重複覆寫，**不得**再經
///   [overrides] 覆寫 `notificationServiceProvider`。
/// * [overrides]：額外的 Provider 覆寫（合併於基礎覆寫之後，後者優先）。
///   （注意：不得與內建的 clockProvider／preferencesStoreProvider／
///   mediaBaseDirectoryProvider／notificationServiceProvider 覆寫重複，
///   Riverpod 禁止同一 provider 在同一 container 覆寫兩次——推進時間請
///   改用 [clock]、替換偏好儲存請改用 [preferencesStore]、替換通知服務
///   請改用 [notifications]。）
///
/// App 初始化時會自動執行一次啟動清理（`lastMaintenanceProvider`），
/// 故 [mediaBaseDirectoryProvider] 一律覆寫為本測試專屬的暫存目錄
/// （不依賴 path_provider 平台通道，也不碰系統真實文件目錄），測試結束
/// 時刪除。目錄以**同步** API 建立：`testWidgets` 的 FakeAsync zone 會
/// 攔截 microtask，測試主體內 `await` 真實的 dart:io 非同步操作會卡死。
Future<void> pumpApp(
  WidgetTester tester, {
  required AppDatabase db,
  Clock? clock,
  Map<String, Object> preferences = const <String, Object>{},
  PreferencesStore? preferencesStore,
  NotificationService? notifications,
  GoRouter? router,
  List<Override> overrides = const <Override>[],
}) async {
  SharedPreferences.setMockInitialValues(preferences);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final Clock effectiveClock = clock ?? FixedClock(kPumpAppDefaultTime);
  final PreferencesStore effectiveStore =
      preferencesStore ?? SharedPreferencesStore(prefs);
  // 通知服務一律以假實作覆寫（預設新建；測試可經 [notifications] 注入
  // 自建假件以取得呼叫記錄）。
  final NotificationService effectiveNotifications =
      notifications ?? FakeNotificationService();
  final Directory mediaBaseDir = Directory.systemTemp.createTempSync(
    'mhi_pump_app_media_',
  );
  addTearDown(() => deleteTempDirectory(mediaBaseDir));

  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(effectiveClock),
        preferencesStoreProvider.overrideWith(
          (Ref ref) async => effectiveStore,
        ),
        mediaBaseDirectoryProvider.overrideWith(
          (Ref ref) async => mediaBaseDir,
        ),
        notificationServiceProvider.overrideWithValue(effectiveNotifications),
        ...overrides,
      ],
      child: router == null
          ? const MyHomeInventoryApp()
          : MaterialApp.router(
              routerConfig: router,
              theme: ThemeData(
                colorSchemeSeed: Colors.teal,
                useMaterial3: true,
              ),
              locale: const Locale('zh', 'TW'),
              supportedLocales: const <Locale>[Locale('zh', 'TW')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
            ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 持續 pump 直到 [finder] 命中或逾時；用於包含永不 settle 的動畫
/// （如進度指示器）的場景。
Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 5),
  Duration interval = const Duration(milliseconds: 50),
}) async {
  final Stopwatch watch = Stopwatch()..start();
  while (finder.evaluate().isEmpty) {
    if (watch.elapsed > timeout) {
      throw StateError(
        'pumpUntil 逾時：找不到 ${finder.describeMatch(Plurality.one)}',
      );
    }
    await tester.pump(interval);
  }
  await tester.pumpAndSettle(interval);
}

/// 測試結束前先卸載 widget tree（取消 drift stream 訂閱）並推進
/// FakeAsync 時鐘（跑完 drift 取消訂閱用的 cache timer），使 addTearDown
/// 的 `db.close()` 不會卡在 drift 的 `_pendingTimers`。
///
/// 背景：widget 測試中只要有元件 watch drift 的 live query（本專案
/// Riverpod 3.5 的 StreamProvider／測試卸載順序），測試結束時 drift 會在
/// FakeAsync zone 排入 `Timer.run` 的 cache 清理 timer；`AppDatabase.close()`
/// 內部 `while (_pendingTimers.isNotEmpty) await ...` 需要該 timer 先被
/// pump 推進，否則整個測試進程會卡死。
///
/// 用法：在測試體內（`createTestDatabase()` 之後）註冊
/// `addTearDown(() => disposeTreeBeforeClose(tester));`。LIFO 保證它比
/// `db.close()` 先執行。
Future<void> disposeTreeBeforeClose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}
