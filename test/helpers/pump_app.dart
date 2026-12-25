import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/app/app.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/core/utils/clock.dart';

import 'fixed_clock.dart';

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
/// * [overrides]：額外的 Provider 覆寫（合併於基礎覆寫之後，後者優先），
///   例如以假實作覆寫 `notificationServiceProvider`。
///   （注意：不得與內建的 clockProvider 覆寫重複，Riverpod 禁止同一
///   provider 在同一 container 覆寫兩次——推進時間請改用 [clock]。）
Future<void> pumpApp(
  WidgetTester tester, {
  required AppDatabase db,
  Clock? clock,
  Map<String, Object> preferences = const <String, Object>{},
  GoRouter? router,
  List<Override> overrides = const <Override>[],
}) async {
  SharedPreferences.setMockInitialValues(preferences);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final Clock effectiveClock = clock ?? FixedClock(kPumpAppDefaultTime);

  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(effectiveClock),
        preferencesStoreProvider.overrideWith(
          (Ref ref) async => SharedPreferencesStore(prefs),
        ),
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
