import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/search/domain/search_repository.dart';
import 'package:my_home_inventory/features/settings/application/index_rebuild_provider.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';
import 'package:my_home_inventory/features/settings/presentation/field_visibility_page.dart';
import 'package:my_home_inventory/features/settings/presentation/reminder_settings_page.dart';
import 'package:my_home_inventory/features/settings/presentation/settings_page.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/tags/data/drift_tag_repository.dart';
import 'package:my_home_inventory/features/tags/data/tag_repository_providers.dart';
import 'package:my_home_inventory/features/tags/presentation/tag_settings_page.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';
import 'package:my_home_inventory/features/trash/presentation/trash_page.dart';

import '../../../helpers/fake_tag_repository.dart';
import '../../../helpers/fake_trash_repository.dart';
import '../../../helpers/fixed_clock.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/throwing_preferences_store.dart';

/// 固定的清理結果（2 件物品、1 個容器、3 個檔案）。
final DateTime _ranAt = DateTime.utc(2026, 1, 15, 8, 30);

MaintenanceSummary _fixedSummary(MaintenanceTrigger trigger) {
  return MaintenanceSummary(
    trigger: trigger,
    ranAt: _ranAt,
    purge: const PurgeResult(
      cutoff: 0,
      purgedNodes: 1,
      purgedItems: 2,
      purgedLots: 2,
      purgedMedia: 3,
      purgedItemTags: 1,
      purgedIdentifiers: 0,
      removedFtsRows: 0,
      relativePaths: <String>['a.jpg', 'b.jpg', 'c.jpg'],
    ),
    deletedFiles: const <String>['a.jpg', 'b.jpg', 'c.jpg'],
    keptReferenced: const <String>[],
    missingFiles: const <String>[],
    failed: const <String, String>{},
  );
}

/// 假清理服務：不碰 DB 與檔案，記錄呼叫並回傳固定摘要。
final class _FakeMaintenanceService extends MaintenanceService {
  _FakeMaintenanceService(AppDatabase db, TrashRepository trash, Clock clock)
    : super(database: db, trashRepository: trash, clock: clock);

  final List<MaintenanceTrigger> calls = <MaintenanceTrigger>[];

  @override
  Future<MaintenanceSummary> purgeAndClean(
    Directory baseDir, {
    required MaintenanceTrigger trigger,
  }) async {
    calls.add(trigger);
    return _fixedSummary(trigger);
  }
}

/// 記錄 `rebuildItemsFts` 呼叫次數的假搜尋 repository（[rebuildError] 非 null
/// 時一律拋出，模擬重建失敗）。
final class _RecordingSearchRepository implements SearchRepository {
  int rebuildCalls = 0;
  Object? rebuildError;

  @override
  Future<void> rebuildItemsFts() async {
    rebuildCalls++;
    final Object? error = rebuildError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<List<SearchHit>> search(String rawQuery) async => const <SearchHit>[];

  @override
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) async {
    return const <SearchHit>[];
  }

  @override
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    return Stream<List<SearchHit>>.value(const <SearchHit>[]);
  }
}

/// 切換到底部第 4 個分頁（設定）。
Future<void> openSettingsTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('shell_tab_3')));
  await tester.pumpAndSettle();
}

/// 拉高測試視窗（預設 800×600 放不下設定清單下半部：資料維護與佔位列），
/// 使所有列都在可視範圍內。須於 pumpApp 之前呼叫。
void useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// 讓 SnackBar 的自動關閉 timer 在測試結束前播完。
Future<void> flushSnackBarTimer(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

/// 從堆疊返回設定分頁（AppBar 返回鍵）。
Future<void> goBack(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}

void main() {
  group('導向', () {
    testWidgets('四個入口分別導向提醒／欄位顯示／標籤管理／最近刪除頁面', (WidgetTester tester) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(tester, db: db);
      await openSettingsTab(tester);
      expect(find.byType(SettingsPage), findsOneWidget);

      final List<(Key, Type)> routes = <(Key, Type)>[
        (const Key('settings_tile_reminders'), ReminderSettingsPage),
        (const Key('settings_tile_fields'), FieldVisibilityPage),
        (const Key('settings_tile_tags'), TagSettingsPage),
        (const Key('settings_tile_trash'), TrashPage),
      ];
      for (final (Key tileKey, Type pageType) in routes) {
        await tester.tap(find.byKey(tileKey));
        await tester.pumpAndSettle();
        expect(find.byType(pageType), findsOneWidget, reason: '$tileKey');
        await goBack(tester);
        expect(find.byType(SettingsPage), findsOneWidget);
      }
    });
  });

  group('摘要文字', () {
    testWidgets('顯示提醒開啟 08:00、欄位關閉數、標籤數與批次數', (WidgetTester tester) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final DriftTagRepository tags = DriftTagRepository(
        db,
        clock: FixedClock(kPumpAppDefaultTime),
      );
      await tags.findOrCreateTag('露營用品');
      await tags.findOrCreateTag('證件');
      await tags.findOrCreateTag('書籍');
      // 一個軟刪除批次（置物櫃子樹）。
      final DriftNodeRepository nodes = DriftNodeRepository(
        db,
        clock: FixedClock(kPumpAppDefaultTime),
      );
      final String spaceId = (await nodes.createSpace(
        '書房',
        TemplateType.custom,
      )).id;
      final Node box = await nodes.createContainer(
        spaceId,
        '置物櫃',
        TemplateType.custom,
      );
      await DriftItemRepository(
        db,
        clock: FixedClock(kPumpAppDefaultTime),
      ).createItem(nodeId: box.id, name: '相簿');
      await DriftTrashRepository(
        db,
        clock: FixedClock(kPumpAppDefaultTime),
      ).softDeleteSubtree(box.id);

      await pumpApp(
        tester,
        db: db,
        preferences: <String, Object>{
          'settings.reminder.enabled': true,
          'settings.reminder.hour': 8,
          'settings.reminder.minute': 0,
          'settings.field_visibility':
              '{"warrantyDate": false, "notes": false}',
        },
      );
      await openSettingsTab(tester);

      expect(find.text('開啟 · 每日 08:00'), findsOneWidget);
      expect(find.text('已關閉 2 個欄位'), findsOneWidget);
      expect(find.text('3 個標籤'), findsOneWidget);
      expect(find.text('1 個批次'), findsOneWidget);
    });

    testWidgets('預設值：提醒已關閉時顯示「已關閉」、全部欄位皆顯示、最近刪除是空的', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(
        tester,
        db: db,
        preferences: <String, Object>{'settings.reminder.enabled': false},
      );
      await openSettingsTab(tester);

      expect(find.text('已關閉'), findsOneWidget);
      expect(find.text('全部欄位皆顯示'), findsOneWidget);
      expect(find.text('0 個標籤'), findsOneWidget);
      expect(find.text('最近刪除是空的'), findsOneWidget);
    });
  });

  group('資料清理', () {
    testWidgets('啟動時自動執行一次（結果顯示為「自動」）→ 確認 → 手動執行 → 結果 SnackBar 與摘要更新', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final _FakeMaintenanceService service = _FakeMaintenanceService(
        db,
        DriftTrashRepository(db),
        FixedClock(kPumpAppDefaultTime),
      );
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          maintenanceServiceProvider.overrideWithValue(service),
        ],
      );
      await openSettingsTab(tester);

      // App 啟動時已自動清理一次，設定頁顯示最近一次（自動）的結果。
      expect(service.calls, <MaintenanceTrigger>[MaintenanceTrigger.startup]);
      expect(
        find.byKey(const Key('settings_tile_maintenance')),
        findsOneWidget,
      );
      expect(find.textContaining('最近一次（自動）：'), findsOneWidget);
      expect(find.textContaining('清除 2 件物品、1 個容器、3 個檔案'), findsOneWidget);

      // 確認對話框：說明清除範圍、危險色、預設焦點在取消。
      await tester.tap(find.byKey(const Key('settings_maintenance_run')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('maintenance_confirm_dialog')),
        findsOneWidget,
      );
      expect(find.textContaining('超過 30 天的軟刪除項目'), findsOneWidget);
      expect(find.textContaining('無任何紀錄引用的媒體檔案'), findsOneWidget);
      final BuildContext dialogContext = tester.element(
        find.byKey(const Key('maintenance_confirm_dialog')),
      );
      final ColorScheme colors = Theme.of(dialogContext).colorScheme;
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('maintenance_confirm')))
            .style
            ?.backgroundColor
            ?.resolve(const <WidgetState>{}),
        colors.error,
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('maintenance_cancel')))
            .autofocus,
        isTrue,
      );

      await tester.tap(find.byKey(const Key('maintenance_confirm')));
      await tester.pumpAndSettle();

      // 只多了一次手動執行；結果 SnackBar 與摘要（來源改為手動）。
      expect(service.calls, <MaintenanceTrigger>[
        MaintenanceTrigger.startup,
        MaintenanceTrigger.manual,
      ]);
      expect(find.text('已清除 2 件物品、1 個容器、3 個檔案'), findsOneWidget);
      expect(find.textContaining('最近一次（手動）：'), findsOneWidget);
      expect(find.textContaining('最近一次（自動）：'), findsNothing);

      await flushSnackBarTimer(tester);
    });

    testWidgets('取消確認 → 不執行清理', (WidgetTester tester) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final _FakeMaintenanceService service = _FakeMaintenanceService(
        db,
        DriftTrashRepository(db),
        FixedClock(kPumpAppDefaultTime),
      );
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          maintenanceServiceProvider.overrideWithValue(service),
        ],
      );
      await openSettingsTab(tester);

      await tester.tap(find.byKey(const Key('settings_maintenance_run')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('maintenance_cancel')));
      await tester.pumpAndSettle();

      // 只剩啟動時的那一次。
      expect(service.calls, <MaintenanceTrigger>[MaintenanceTrigger.startup]);
      expect(find.byKey(const Key('maintenance_confirm_dialog')), findsNothing);
      expect(find.textContaining('已清除'), findsNothing);
    });

    testWidgets('手動清理失敗 → 錯誤 SnackBar、摘要顯示上次清理未完成', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);
      final _FailingMaintenanceService service = _FailingMaintenanceService(
        db,
        DriftTrashRepository(db),
        FixedClock(kPumpAppDefaultTime),
      );
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          maintenanceServiceProvider.overrideWithValue(service),
        ],
      );
      await openSettingsTab(tester);

      await tester.tap(find.byKey(const Key('settings_maintenance_run')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('maintenance_confirm')));
      await tester.pumpAndSettle();

      expect(service.manualCalls, 1);
      // 失敗訊息（maintenanceErrorMessage 的 StateError 分支）。
      expect(find.textContaining('清理已取消：資料狀態與保留政策不一致'), findsOneWidget);
      expect(find.text('上次清理未完成'), findsOneWidget);
      // 動作失敗經 FlutterError.reportError 上報（library maintenance）。
      expect(
        reported.where(
          (FlutterErrorDetails details) =>
              details.library == 'maintenance' &&
              details.exception is StateError,
        ),
        hasLength(1),
      );

      await flushSnackBarTimer(tester);
    });

    testWidgets('啟動清理失敗 → 副標題同樣顯示上次清理未完成（覆蓋自動來源）', (WidgetTester tester) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);
      final CountingTrashRepository repo = CountingTrashRepository()
        ..purgeError = StateError('測試用：啟動清理失敗');

      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[trashRepositoryProvider.overrideWithValue(repo)],
      );
      await openSettingsTab(tester);

      // 啟動清理（自動來源）失敗：state 為 AsyncError → 副標題「上次清理
      // 未完成」，與手動失敗同一呈現；App 不崩潰。
      expect(find.text('上次清理未完成'), findsOneWidget);
      expect(
        reported.where(
          (FlutterErrorDetails details) =>
              details.library == 'maintenance' &&
              details.exception is StateError,
        ),
        hasLength(1),
      );
    });
  });

  group('重建搜尋索引', () {
    testWidgets('確認（取消 autofocus）→ 執行 → 成功 SnackBar；取消則不執行', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final _RecordingSearchRepository search = _RecordingSearchRepository();
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          searchRepositoryProvider.overrideWithValue(search),
        ],
      );
      await openSettingsTab(tester);

      // 取消：不執行。
      await tester.tap(find.byKey(const Key('settings_index_rebuild_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('index_rebuild_confirm_dialog')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('index_rebuild_confirm_dialog')),
          matching: find.textContaining('可能需要數秒'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('index_rebuild_cancel')))
            .autofocus,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('index_rebuild_cancel')));
      await tester.pumpAndSettle();
      expect(search.rebuildCalls, 0);
      expect(find.text('已重建搜尋索引'), findsNothing);

      // 確認：執行一次並顯示成功 SnackBar。
      await tester.tap(find.byKey(const Key('settings_index_rebuild_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('index_rebuild_confirm')));
      await tester.pumpAndSettle();
      expect(search.rebuildCalls, 1);
      expect(find.text('已重建搜尋索引'), findsOneWidget);

      await flushSnackBarTimer(tester);
    });

    testWidgets('以真實 DB 驗證：索引清空後重建可搜尋', (WidgetTester tester) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final DriftNodeRepository nodes = DriftNodeRepository(
        db,
        clock: FixedClock(kPumpAppDefaultTime),
      );
      final String spaceId = (await nodes.createSpace(
        '書房',
        TemplateType.custom,
      )).id;
      await DriftItemRepository(
        db,
        clock: FixedClock(kPumpAppDefaultTime),
      ).createItem(nodeId: spaceId, name: '保溫瓶');
      await pumpApp(tester, db: db);
      // 模擬索引損毀。
      await db.customStatement('DELETE FROM items_fts');
      await openSettingsTab(tester);

      await tester.tap(find.byKey(const Key('settings_index_rebuild_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('index_rebuild_confirm')));
      await tester.pumpAndSettle();

      final BuildContext context = tester.element(find.byType(SettingsPage));
      final List<SearchHit> hits = await ProviderScope.containerOf(context)
          .read(searchRepositoryProvider)
          .search('保溫瓶');
      expect(hits, hasLength(1));

      await flushSnackBarTimer(tester);
    });
  });

  group('Phase 4 佔位列', () {
    testWidgets('本機備份與 CSV/Excel 匯出匯入為停用列並標示「將於 Phase 4 提供」', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(tester, db: db);
      await openSettingsTab(tester);

      expect(find.text('本機備份'), findsOneWidget);
      expect(find.text('CSV/Excel 匯出匯入'), findsOneWidget);
      expect(find.text('將於 Phase 4 提供'), findsNWidgets(2));
      for (final Key key in <Key>[
        const Key('settings_placeholder_backup'),
        const Key('settings_placeholder_export'),
      ]) {
        final Finder tile = find.descendant(
          of: find.byKey(key),
          matching: find.byType(ListTile),
        );
        expect(tile, findsOneWidget);
        expect(tester.widget<ListTile>(tile).enabled, isFalse);
        expect(tester.widget<ListTile>(tile).onTap, isNull);
      }
      // 不再出現 P2-6 佔位文案。
      expect(find.text('將於 P2-6 實作'), findsNothing);
    });
  });

  group('失敗不得靜默', () {
    List<FlutterErrorDetails> installErrorCollector() {
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);
      return reported;
    }

    testWidgets('手動清理執行中：顯示「清理中…」與進度指示器、按鈕停用；完成後顯示結果', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final _SlowMaintenanceService service = _SlowMaintenanceService(
        db,
        DriftTrashRepository(db),
        FixedClock(kPumpAppDefaultTime),
      );
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          maintenanceServiceProvider.overrideWithValue(service),
        ],
      );
      await openSettingsTab(tester);

      await tester.tap(find.byKey(const Key('settings_maintenance_run')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('maintenance_confirm')));
      // 不 settle：清理尚未完成（進度指示器會持續動畫）。
      await tester.pump();
      await tester.pump();

      expect(find.text('清理中…'), findsOneWidget);
      expect(
        find.byKey(const Key('settings_maintenance_progress')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('settings_maintenance_run')), findsNothing);
      expect(find.textContaining('已清除'), findsNothing);

      service.gate.complete();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_maintenance_progress')),
        findsNothing,
      );
      expect(find.byKey(const Key('settings_maintenance_run')), findsOneWidget);
      expect(find.text('已清除 2 件物品、1 個容器、3 個檔案'), findsOneWidget);

      await flushSnackBarTimer(tester);
    });

    testWidgets('重建搜尋索引失敗 → 錯誤 SnackBar、上報 index_rebuild、按鈕恢復可用', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final List<FlutterErrorDetails> reported = installErrorCollector();
      final _RecordingSearchRepository search = _RecordingSearchRepository()
        ..rebuildError = StateError('測試用：索引重建失敗');
      await pumpApp(
        tester,
        db: db,
        overrides: <Override>[
          searchRepositoryProvider.overrideWithValue(search),
        ],
      );
      await openSettingsTab(tester);

      await tester.tap(find.byKey(const Key('settings_index_rebuild_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('index_rebuild_confirm')));
      await tester.pumpAndSettle();

      expect(search.rebuildCalls, 1);
      expect(find.text('已重建搜尋索引'), findsNothing);
      expect(find.text(kIndexRebuildFailedMessage), findsOneWidget);
      expect(
        reported.where(
          (FlutterErrorDetails details) => details.library == 'index_rebuild',
        ),
        hasLength(1),
      );
      expect(
        find.byKey(const Key('settings_index_rebuild_button')),
        findsOneWidget,
      );

      await flushSnackBarTimer(tester);
    });

    testWidgets('各摘要來源載入失敗 → 該列顯示載入失敗文案（不崩潰、不靜默）', (WidgetTester tester) async {
      useTallSurface(tester);
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      // 啟動提醒同步讀取偏好失敗會經 FlutterError.reportError 上報
      // （library reminder_sync，不靜默）；widget 測試需攔截收集。
      final List<FlutterErrorDetails> reminderSyncReported =
          installErrorCollector();
      await pumpApp(
        tester,
        db: db,
        preferencesStore: ThrowingPreferencesStore(),
        overrides: <Override>[
          tagRepositoryProvider.overrideWithValue(
            DelegatingTagRepository(
              DriftTagRepository(db),
              watchActiveTagsOverride: () =>
                  Stream<List<Tag>>.error(StateError('測試用：標籤載入失敗')),
            ),
          ),
          trashRepositoryProvider.overrideWithValue(
            DelegatingTrashRepository(
              DriftTrashRepository(db),
              watchDeletedBatchesOverride: () =>
                  Stream<List<DeletedBatchInfo>>.error(
                    StateError('測試用：最近刪除載入失敗'),
                  ),
            ),
          ),
        ],
      );
      await openSettingsTab(tester);

      // 提醒設定與欄位顯示皆由偏好載入 → 各顯示一次「載入設定失敗」。
      expect(find.text('載入設定失敗'), findsNWidgets(2));
      expect(find.text('載入標籤失敗'), findsOneWidget);
      expect(find.text('載入最近刪除失敗'), findsOneWidget);
      // 其餘列（資料清理、重建索引、佔位列）不受影響。
      expect(find.text('資料清理'), findsOneWidget);
      expect(find.text('重建搜尋索引'), findsOneWidget);
      // 啟動提醒同步的讀取失敗已上報（不靜默）。
      expect(
        reminderSyncReported.where(
          (FlutterErrorDetails details) => details.library == 'reminder_sync',
        ),
        hasLength(1),
      );
    });
  });
}

/// 手動清理一律拋 StateError 的假服務（啟動自動清理成功）。
final class _FailingMaintenanceService extends _FakeMaintenanceService {
  _FailingMaintenanceService(super.db, super.trash, super.clock);

  int manualCalls = 0;

  @override
  Future<MaintenanceSummary> purgeAndClean(
    Directory baseDir, {
    required MaintenanceTrigger trigger,
  }) async {
    if (trigger == MaintenanceTrigger.manual) {
      manualCalls++;
      throw StateError('purgeExpired: 測試用保留政策衝突，本次清理已回滾。');
    }
    return super.purgeAndClean(baseDir, trigger: trigger);
  }
}

/// 手動清理會等待 [gate] 的假服務（供驗證執行中的 UI 狀態）。
final class _SlowMaintenanceService extends _FakeMaintenanceService {
  _SlowMaintenanceService(super.db, super.trash, super.clock);

  final Completer<void> gate = Completer<void>();

  @override
  Future<MaintenanceSummary> purgeAndClean(
    Directory baseDir, {
    required MaintenanceTrigger trigger,
  }) async {
    if (trigger == MaintenanceTrigger.manual) {
      calls.add(trigger);
      await gate.future;
      return _fixedSummary(trigger);
    }
    return super.purgeAndClean(baseDir, trigger: trigger);
  }
}
