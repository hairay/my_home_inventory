import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/app/app.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';

import '../helpers/fake_trash_repository.dart';
import '../helpers/pump_app.dart';
import '../helpers/test_database.dart';

/// App 啟動時自動執行一次資料清理（`MyHomeInventoryApp` 初始化 →
/// `lastMaintenanceProvider.runAtStartup`）。
void main() {
  testWidgets('初始化時執行一次（假 repository 計數 = 1），結果記於 lastMaintenanceProvider', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final CountingTrashRepository repo = CountingTrashRepository();

    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[trashRepositoryProvider.overrideWithValue(repo)],
    );
    // 啟動清理以 microtask 延後到首幀之後；pumpAndSettle 已使其完成。
    await tester.pumpAndSettle();

    expect(find.byType(MyHomeInventoryApp), findsOneWidget);
    expect(find.byType(HomePage), findsOneWidget);
    expect(repo.purgeCalls, 1);

    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(HomePage)),
      listen: false,
    );
    final AsyncValue<MaintenanceSummary?> state = container.read(
      lastMaintenanceProvider,
    );
    expect(state, isA<AsyncData<MaintenanceSummary?>>());
    expect(state.value?.trigger, MaintenanceTrigger.startup);
    expect(state.value?.ranAt, kPumpAppDefaultTime);
  });

  testWidgets('再次 pump（同一個 App 實例）不會重複執行', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final CountingTrashRepository repo = CountingTrashRepository();
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[trashRepositoryProvider.overrideWithValue(repo)],
    );

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    expect(repo.purgeCalls, 1);
  });

  testWidgets('啟動清理失敗不阻塞 App：首頁正常顯示、例外經 reportError 上報（library maintenance）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final CountingTrashRepository repo = CountingTrashRepository()
      ..purgeError = StateError('測試用：啟動清理失敗');
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[trashRepositoryProvider.overrideWithValue(repo)],
    );
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(repo.purgeCalls, 1);
    expect(
      reported.where(
        (FlutterErrorDetails details) => details.library == 'maintenance',
      ),
      hasLength(1),
    );
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(HomePage)),
      listen: false,
    );
    // 失敗後 state 轉為 AsyncError（與手動清理失敗一致，設定頁顯示
    // 「上次清理未完成」；`.value` 為 null）。
    expect(
      container.read(lastMaintenanceProvider),
      isA<AsyncError<MaintenanceSummary?>>(),
    );
    expect(container.read(lastMaintenanceProvider).value, isNull);
  });
}
