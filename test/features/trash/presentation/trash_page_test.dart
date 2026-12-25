import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';
import 'package:my_home_inventory/features/trash/domain/trash_repository.dart';
import 'package:my_home_inventory/features/trash/presentation/trash_page.dart';

import '../../../helpers/fake_trash_repository.dart';
import '../../../helpers/fixed_clock.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';

/// 批次刪除時間：pumpApp 的「今天」（2026-01-15 08:30 UTC）前 10 天。
final DateTime _deletedAt = DateTime.utc(2026, 1, 5, 12, 0);

/// 書房 → 置物櫃 → 相簿、遙控器；軟刪除置物櫃子樹
/// （1 個容器、2 件物品；名稱：置物櫃、相簿、遙控器）。
Future<SoftDeleteResult> _seedDeletedBatch(AppDatabase db) async {
  final DriftNodeRepository nodes = DriftNodeRepository(
    db,
    clock: FixedClock(_deletedAt),
  );
  final DriftItemRepository items = DriftItemRepository(
    db,
    clock: FixedClock(_deletedAt),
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
  await items.createItem(nodeId: box.id, name: '相簿');
  await items.createItem(nodeId: box.id, name: '遙控器');
  return DriftTrashRepository(
    db,
    clock: FixedClock(_deletedAt),
  ).softDeleteSubtree(box.id);
}

/// 開啟最近刪除頁（從首頁 push `/settings/trash`）。
Future<void> openTrashPage(WidgetTester tester) async {
  final BuildContext context = tester.element(find.byType(HomePage));
  unawaited(context.push('/settings/trash'));
  await tester.pumpAndSettle();
  expect(find.byType(TrashPage), findsOneWidget);
}

Future<void> flushSnackBarTimer(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

/// 所有節點與物品的 (deleted_at, delete_batch_id)。
Future<({List<int?> nodes, List<int?> items, List<String?> batches})>
_softDeleteState(AppDatabase db) async {
  final List<QueryRow> nodeRows = await db
      .customSelect('SELECT deleted_at, delete_batch_id FROM nodes ORDER BY id')
      .get();
  final List<QueryRow> itemRows = await db
      .customSelect('SELECT deleted_at, delete_batch_id FROM items ORDER BY id')
      .get();
  return (
    nodes: nodeRows
        .map((QueryRow r) => r.readNullable<int>('deleted_at'))
        .toList(),
    items: itemRows
        .map((QueryRow r) => r.readNullable<int>('deleted_at'))
        .toList(),
    batches: <String?>[
      ...nodeRows.map(
        (QueryRow r) => r.readNullable<String>('delete_batch_id'),
      ),
      ...itemRows.map(
        (QueryRow r) => r.readNullable<String>('delete_batch_id'),
      ),
    ],
  );
}

void main() {
  testWidgets('批次卡片顯示：N 件物品 · M 個容器、剩餘天數、sampleNames 與刪除日期', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SoftDeleteResult deleted = await _seedDeletedBatch(db);
    final String batchId = deleted.batchId;

    await pumpApp(tester, db: db);
    await openTrashPage(tester);

    expect(find.byKey(Key('trash_batch_$batchId')), findsOneWidget);
    expect(find.byKey(Key('trash_batch_counts_$batchId')), findsOneWidget);
    expect(find.text('2 件物品 · 1 個容器'), findsOneWidget);
    // 保留期 30 天 − 已過 10 個日曆日。
    expect(find.byKey(Key('trash_batch_remaining_$batchId')), findsOneWidget);
    expect(find.text('剩餘 20 天後永久清除'), findsOneWidget);
    // sampleNames：先節點名再物品名。
    expect(find.text('置物櫃、相簿、遙控器'), findsOneWidget);
    // 刪除日期（本地日期；以 UTC 正午刪除，各時區皆為同一天）。
    expect(find.byKey(Key('trash_batch_deleted_at_$batchId')), findsOneWidget);
    expect(find.textContaining('2026/01/05'), findsOneWidget);
    expect(find.textContaining('刪除於'), findsOneWidget);
    // 保留期說明。
    expect(find.textContaining('保留 30 天'), findsOneWidget);
    expect(find.byKey(const Key('trash_empty')), findsNothing);
  });

  testWidgets(
    '還原確認（取消 autofocus）→ 還原：nodes/items 的 deleted_at 為 NULL、批次消失、SnackBar',
    (WidgetTester tester) async {
      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      final SoftDeleteResult deleted = await _seedDeletedBatch(db);
      final String batchId = deleted.batchId;

      await pumpApp(tester, db: db);
      await openTrashPage(tester);

      await tester.tap(find.byKey(Key('trash_restore_$batchId')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('trash_restore_dialog')), findsOneWidget);
      expect(find.text('還原此批次？'), findsOneWidget);
      final Finder dialog = find.byKey(const Key('trash_restore_dialog'));
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('將還原 2 件物品與 1 個容器'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('置物櫃、相簿、遙控器'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('trash_restore_cancel')))
            .autofocus,
        isTrue,
      );

      await tester.tap(find.byKey(const Key('trash_restore_confirm')));
      await tester.pumpAndSettle();

      // DB：節點與物品全部還原（deleted_at 與 delete_batch_id 皆為 NULL）。
      final state = await _softDeleteState(db);
      expect(state.nodes, everyElement(isNull));
      expect(state.items, everyElement(isNull));
      expect(state.batches, everyElement(isNull));
      // 批次自清單消失、顯示空狀態。
      expect(find.byKey(Key('trash_batch_$batchId')), findsNothing);
      expect(find.byKey(const Key('trash_empty')), findsOneWidget);
      expect(find.text('最近刪除是空的'), findsOneWidget);
      // 成功 SnackBar。
      expect(find.text('已還原 2 件物品'), findsOneWidget);

      await flushSnackBarTimer(tester);
    },
  );

  testWidgets('取消還原 → DB 與清單皆不變', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SoftDeleteResult deleted = await _seedDeletedBatch(db);
    final String batchId = deleted.batchId;

    await pumpApp(tester, db: db);
    await openTrashPage(tester);
    final before = await _softDeleteState(db);

    await tester.tap(find.byKey(Key('trash_restore_$batchId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trash_restore_cancel')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('trash_restore_dialog')), findsNothing);
    final after = await _softDeleteState(db);
    expect(after.nodes, orderedEquals(before.nodes));
    expect(after.items, orderedEquals(before.items));
    expect(after.batches, orderedEquals(before.batches));
    expect(find.byKey(Key('trash_batch_$batchId')), findsOneWidget);
    expect(find.byKey(const Key('trash_empty')), findsNothing);
    expect(find.textContaining('已還原'), findsNothing);
  });

  testWidgets('空狀態：沒有軟刪除資料時顯示「最近刪除是空的」', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);
    await openTrashPage(tester);

    expect(find.text('最近刪除'), findsOneWidget);
    expect(find.byKey(const Key('trash_empty')), findsOneWidget);
    expect(find.text('最近刪除是空的'), findsOneWidget);
    expect(find.byKey(const Key('trash_batch_list')), findsNothing);
  });

  testWidgets('多個批次依刪除時間新 → 舊排列，並以即時查詢反映新的軟刪除', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final FixedClock clock = FixedClock(kPumpAppDefaultTime);
    final DriftNodeRepository nodes = DriftNodeRepository(db, clock: clock);
    final DriftItemRepository items = DriftItemRepository(db, clock: clock);
    final String spaceId = (await nodes.createSpace(
      '書房',
      TemplateType.custom,
    )).id;
    final Item album = await items.createItem(nodeId: spaceId, name: '相簿');
    final Item torch = await items.createItem(nodeId: spaceId, name: '手電筒');
    final DriftTrashRepository trash = DriftTrashRepository(db, clock: clock);
    final SoftDeleteResult older = await DriftTrashRepository(
      db,
      clock: FixedClock(kPumpAppDefaultTime.subtract(const Duration(days: 1))),
    ).softDeleteItem(album.id);

    await pumpApp(tester, db: db);
    await openTrashPage(tester);
    expect(find.byKey(Key('trash_batch_${older.batchId}')), findsOneWidget);
    expect(find.text('相簿'), findsOneWidget);

    // 頁面開啟期間新增軟刪除（時間較新）→ 新批次出現在最前面（新 → 舊）。
    final SoftDeleteResult newer = await trash.softDeleteItem(torch.id);
    await tester.pumpAndSettle();

    final Finder olderCard = find.byKey(Key('trash_batch_${older.batchId}'));
    final Finder newerCard = find.byKey(Key('trash_batch_${newer.batchId}'));
    expect(olderCard, findsOneWidget);
    expect(newerCard, findsOneWidget);
    expect(
      tester.getTopLeft(newerCard).dy,
      lessThan(tester.getTopLeft(olderCard).dy),
    );
  });

  testWidgets('還原失敗 → 錯誤 SnackBar（上報 trash_actions）、批次仍在、DB 不變', (
    WidgetTester tester,
  ) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    final SoftDeleteResult deleted = await _seedDeletedBatch(db);
    final String batchId = deleted.batchId;
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        trashRepositoryProvider.overrideWithValue(
          DelegatingTrashRepository(
            DriftTrashRepository(db, clock: FixedClock(kPumpAppDefaultTime)),
            restoreBatchOverride: (String id) async =>
                throw EntityNotFoundException('DeleteBatch', id),
          ),
        ),
      ],
    );
    await openTrashPage(tester);
    final before = await _softDeleteState(db);

    await tester.tap(find.byKey(Key('trash_restore_$batchId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trash_restore_confirm')));
    await tester.pumpAndSettle();

    // 失敗 SnackBar（trashActionErrorMessage）；沒有成功訊息。
    expect(find.text('此批次已不存在，可能已被還原或清除'), findsOneWidget);
    expect(find.textContaining('已還原'), findsNothing);
    expect(
      reported.where(
        (FlutterErrorDetails details) => details.library == 'trash_actions',
      ),
      hasLength(1),
    );
    // 批次仍在、DB 不變。
    expect(find.byKey(Key('trash_batch_$batchId')), findsOneWidget);
    expect(find.byKey(const Key('trash_empty')), findsNothing);
    final after = await _softDeleteState(db);
    expect(after.nodes, orderedEquals(before.nodes));
    expect(after.items, orderedEquals(before.items));
    expect(after.batches, orderedEquals(before.batches));

    await flushSnackBarTimer(tester);
  });

  testWidgets('載入最近刪除失敗 → 顯示失敗文案（不崩潰）', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(
      tester,
      db: db,
      overrides: <Override>[
        trashRepositoryProvider.overrideWithValue(
          DelegatingTrashRepository(
            DriftTrashRepository(db, clock: FixedClock(kPumpAppDefaultTime)),
            watchDeletedBatchesOverride: () =>
                Stream<List<DeletedBatchInfo>>.error(
                  StateError('測試用：最近刪除載入失敗'),
                ),
          ),
        ),
      ],
    );
    await openTrashPage(tester);

    expect(find.byKey(const Key('trash_error')), findsOneWidget);
    expect(find.text('載入最近刪除失敗，請稍後再試'), findsOneWidget);
    expect(find.byKey(const Key('trash_empty')), findsNothing);
    expect(find.byKey(const Key('trash_batch_list')), findsNothing);
  });

  testWidgets('已超過保留期的批次由 App 啟動清理永久清除，不會出現在最近刪除', (WidgetTester tester) async {
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    // 於「今天」的 31 天前軟刪除（pumpApp 的時鐘＝今天）。
    final DateTime expiredAt = kPumpAppDefaultTime.subtract(
      const Duration(days: 31),
    );
    final DriftNodeRepository nodes = DriftNodeRepository(
      db,
      clock: FixedClock(expiredAt),
    );
    final DriftItemRepository items = DriftItemRepository(
      db,
      clock: FixedClock(expiredAt),
    );
    final String spaceId = (await nodes.createSpace(
      '書房',
      TemplateType.custom,
    )).id;
    final Item album = await items.createItem(nodeId: spaceId, name: '相簿');
    final SoftDeleteResult expired = await DriftTrashRepository(
      db,
      clock: FixedClock(expiredAt),
    ).softDeleteItem(album.id);

    // App 啟動時自動清理（purgeExpired，時鐘＝今天）→ 批次永久清除。
    await pumpApp(tester, db: db);
    await openTrashPage(tester);

    final BuildContext context = tester.element(find.byType(TrashPage));
    final MaintenanceSummary? startup = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(lastMaintenanceProvider).value;
    expect(startup?.trigger, MaintenanceTrigger.startup);
    expect(startup?.purge.purgedItems, 1);
    expect(find.byKey(Key('trash_batch_${expired.batchId}')), findsNothing);
    expect(find.byKey(const Key('trash_empty')), findsOneWidget);
    final QueryRow rows = await db
        .customSelect('SELECT COUNT(*) AS n FROM items')
        .getSingle();
    expect(rows.read<int>('n'), 0);
  });
}
