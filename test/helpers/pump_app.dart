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

import 'fixed_clock.dart';

/// 測試用預設固定時間（2026-01-15 08:30 UTC）。
final DateTime kPumpAppDefaultTime = DateTime.utc(2026, 1, 15, 8, 30);

/// 以 in-memory 資料庫與 mock 偏好值建構 App 環境並 pump。
///
/// * [db]：必填；通常為 `createTestDatabase()` 的 in-memory 資料庫。
/// * [clock]：注入 [clockProvider]；未提供時用固定時間 [kPumpAppDefaultTime]。
/// * [preferences]：經 `SharedPreferences.setMockInitialValues` 餵給
///   [SharedPreferencesStore]。
/// * [router]：未提供時使用 `routerProvider` 的真實路由。
/// * [overrides]：額外的 Provider 覆寫（合併於基礎覆寫之後，後者優先），
///   例如以假實作覆寫 `notificationServiceProvider`。
Future<void> pumpApp(
  WidgetTester tester, {
  required AppDatabase db,
  FixedClock? clock,
  Map<String, Object> preferences = const <String, Object>{},
  GoRouter? router,
  List<Override> overrides = const <Override>[],
}) async {
  SharedPreferences.setMockInitialValues(preferences);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final FixedClock fixedClock = clock ?? FixedClock(kPumpAppDefaultTime);

  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(fixedClock),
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
