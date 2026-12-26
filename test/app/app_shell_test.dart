import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/shell/app_shell.dart';
import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/camera_capture/presentation/capture_page.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/presentation/item_detail_page.dart';
import 'package:my_home_inventory/features/search/presentation/search_page.dart';
import 'package:my_home_inventory/features/settings/presentation/settings_page.dart';
import 'package:my_home_inventory/features/spaces/presentation/container_page.dart';
import 'package:my_home_inventory/features/spaces/presentation/spaces_page.dart';

import '../helpers/pump_app.dart' show disposeTreeBeforeClose, pumpApp;
import '../helpers/test_database.dart';

/// 記錄呼叫的假通知服務，驗證 pumpApp 的 overrides 擴充點。
class RecordingNotificationService implements NotificationService {
  int ensureInitializedCalls = 0;
  int cancelAllCalls = 0;
  final List<DigestSummary> shownDigests = <DigestSummary>[];

  @override
  Future<void> ensureInitialized() async {
    ensureInitializedCalls++;
  }

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showDailyDigest(DigestSummary digest) async {
    shownDigests.add(digest);
  }

  @override
  Future<void> scheduleDailyReminder(
    ReminderSettings settings,
    DigestSummary digest,
  ) async {}

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
  }
}

/// 讀取殼層目前作用中的分頁 index（IndexedStack 的 index 與
/// navigationShell.currentIndex 必須一致）。
///
/// 注意：go_router 會把非作用中 branch 包在 `Offstage` 內，因此不能用
/// HomePage 當錨點（會被 skipOffstage 濾掉），改以永遠在舞台上的
/// AppShell 為錨點往下找 IndexedStack。
int currentTabIndex(WidgetTester tester) {
  final AppShell shell = tester.widget<AppShell>(find.byType(AppShell));
  final IndexedStack stack = tester.widget<IndexedStack>(
    find.descendant(
      of: find.byType(AppShell),
      matching: find.byType(IndexedStack),
    ),
  );
  expect(stack.index, equals(shell.navigationShell.currentIndex));
  return shell.navigationShell.currentIndex;
}

void main() {
  testWidgets('依序顯示 4 個分頁標籤，預設在首頁', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    expect(find.byKey(const Key('shell_tab_0')), findsOneWidget);
    expect(find.byKey(const Key('shell_tab_1')), findsOneWidget);
    expect(find.byKey(const Key('shell_tab_2')), findsOneWidget);
    expect(find.byKey(const Key('shell_tab_3')), findsOneWidget);
    expect(find.text('首頁'), findsWidgets);
    expect(find.text('空間'), findsWidgets);
    expect(find.text('搜尋'), findsWidgets);
    expect(find.text('設定'), findsWidgets);
    expect(find.byKey(const Key('shell_capture_fab')), findsOneWidget);
    expect(currentTabIndex(tester), equals(0));
  });

  testWidgets('點擊各分頁切換到對應頁面', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    await tester.tap(find.byKey(const Key('shell_tab_1')));
    await tester.pumpAndSettle();
    expect(currentTabIndex(tester), equals(1));
    expect(find.byType(SpacesPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('shell_tab_2')));
    await tester.pumpAndSettle();
    expect(currentTabIndex(tester), equals(2));
    expect(find.byType(SearchPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('shell_tab_3')));
    await tester.pumpAndSettle();
    expect(currentTabIndex(tester), equals(3));
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('shell_tab_0')));
    await tester.pumpAndSettle();
    expect(currentTabIndex(tester), equals(0));
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('分頁狀態保留：首頁→空間→回首頁，HomePage State 仍為同一實例', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    final HomePageState before = tester.state<HomePageState>(
      find.byType(HomePage),
    );

    await tester.tap(find.byKey(const Key('shell_tab_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shell_tab_0')));
    await tester.pumpAndSettle();

    final HomePageState after = tester.state<HomePageState>(
      find.byType(HomePage),
    );

    expect(identical(before, after), isTrue);
  });

  testWidgets('點擊目前分頁（initialLocation）回到該分頁根路由後 State 亦保留', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    final HomePageState before = tester.state<HomePageState>(
      find.byType(HomePage),
    );

    await tester.tap(find.byKey(const Key('shell_tab_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shell_tab_0')));
    await tester.pumpAndSettle();
    // 再次點擊目前分頁：goBranch(initialLocation: true)。
    await tester.tap(find.byKey(const Key('shell_tab_0')));
    await tester.pumpAndSettle();

    expect(currentTabIndex(tester), equals(0));
    final HomePageState after = tester.state<HomePageState>(
      find.byType(HomePage),
    );
    expect(identical(before, after), isTrue);
  });

  testWidgets('中央 FAB 點擊 → 進入 /capture 建檔頁，可返回首頁', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    await tester.tap(find.byKey(const Key('shell_capture_fab')));
    await tester.pumpAndSettle();

    expect(find.byType(CapturePage), findsOneWidget);
    expect(find.text('拍照建檔與確認'), findsOneWidget);

    // AppBar 返回鍵（zh-TW 下 tooltip 已本地化，故直接找 BackButton）回到殼層。
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(currentTabIndex(tester), equals(0));
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets(
    "context.push('/spaces/abc') → ContainerPage 收到 nodeId == 'abc'",
    (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(tester, db: db);

      final BuildContext context = tester.element(find.byType(HomePage));
      unawaited(context.push('/spaces/abc'));
      await tester.pumpAndSettle();

      expect(find.byType(ContainerPage), findsOneWidget);
      expect(
        tester.widget<ContainerPage>(find.byType(ContainerPage)).nodeId,
        equals('abc'),
      );
    },
  );

  testWidgets(
    "context.push('/items/xyz') → ItemDetailPage 收到 itemId == 'xyz'",
    (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(tester, db: db);

      final BuildContext context = tester.element(find.byType(HomePage));
      unawaited(context.push('/items/xyz'));
      await tester.pumpAndSettle();

      expect(find.byType(ItemDetailPage), findsOneWidget);
      expect(
        tester.widget<ItemDetailPage>(find.byType(ItemDetailPage)).itemId,
        equals('xyz'),
      );
    },
  );

  testWidgets('未知路由回到 /home', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    final BuildContext context = tester.element(find.byType(HomePage));
    context.go('/definitely/unknown');
    await tester.pumpAndSettle();

    expect(currentTabIndex(tester), equals(0));
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('pumpApp 可注入 notificationService 假實作（提醒同步不觸碰平台）', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final RecordingNotificationService fake = RecordingNotificationService();
    await pumpApp(tester, db: db, notifications: fake);

    final BuildContext context = tester.element(find.byType(HomePage));
    final ProviderContainer container = ProviderScope.containerOf(context);
    final NotificationService service = container.read(
      notificationServiceProvider,
    );
    expect(service, same(fake));

    await service.cancelAll();
    await service.showDailyDigest(
      const DigestSummary(expiredCount: 1, expiringCount: 2, lowStockCount: 3),
    );

    expect(fake.cancelAllCalls, equals(1));
    expect(fake.shownDigests, hasLength(1));
    expect(fake.shownDigests.single.expiredCount, equals(1));
  });

  testWidgets('分頁鍵語意宣告為已選取／未選取按鈕，隨切換更新', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();

    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    // 初始：首頁（tab 0）選取、空間（tab 1）未選取；皆為按鈕。
    expect(
      tester.getSemantics(find.byKey(const Key('shell_tab_0'))),
      matchesSemantics(
        label: '首頁',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const Key('shell_tab_1'))),
      matchesSemantics(
        label: '空間',
        isButton: true,
        hasSelectedState: true,
        isSelected: false,
      ),
    );

    // 切換到空間分頁後，選取狀態互換。
    await tester.tap(find.byKey(const Key('shell_tab_1')));
    await tester.pumpAndSettle();

    expect(
      tester.getSemantics(find.byKey(const Key('shell_tab_0'))),
      matchesSemantics(
        label: '首頁',
        isButton: true,
        hasSelectedState: true,
        isSelected: false,
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const Key('shell_tab_1'))),
      matchesSemantics(
        label: '空間',
        isButton: true,
        hasSelectedState: true,
        isSelected: true,
      ),
    );

    // SemanticsHandle 必須在測試本體內釋放（tearDown 時已逾檢查時點）。
    handle.dispose();
  });
}
