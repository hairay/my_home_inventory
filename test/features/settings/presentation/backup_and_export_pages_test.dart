import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/test_database.dart';

void main() {
  testWidgets('BackupPage 顯示未備份提醒、未加密警告與加密備份欄位', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(tester, db: db);

    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_tile_backup')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('backup_reminder_banner')), findsOneWidget);
    expect(find.textContaining('尚未建立任何備份'), findsOneWidget);
    expect(find.byKey(const Key('backup_unencrypted_warning')), findsOneWidget);
    expect(find.byKey(const Key('backup_password_field')), findsOneWidget);
    expect(
      find.byKey(const Key('backup_export_encrypted_button')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('backup_restore_encrypted_button')),
      findsOneWidget,
    );

    // 空白密碼按下加密備份時應顯示錯誤提示而非拋出例外。
    await tester.tap(find.byKey(const Key('backup_export_encrypted_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup_status_message')), findsOneWidget);
    expect(find.textContaining('請輸入加密備份密碼'), findsOneWidget);
  });

  testWidgets('BackupPage 依上次備份時間顯示距離天數或逾期提醒', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final now = DateTime.utc(2026, 2, 15, 8, 30);
    final oldBackup = now.subtract(const Duration(days: 35));
    final db = createTestDatabase();
    addTearDown(() => disposeTreeBeforeClose(tester));
    await pumpApp(
      tester,
      db: db,
      clock: FixedClock(now),
      preferences: <String, Object>{
        'settings.backup.last_at_ms': oldBackup.millisecondsSinceEpoch,
      },
    );

    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_tile_backup')));
    await tester.pumpAndSettle();

    expect(find.textContaining('距離上次備份已 35 天'), findsOneWidget);
  });

  testWidgets('ExportImportPage 支援 CSV 預覽錯誤報告與匯入有效列', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = createTestDatabase();
    final nodeRepo = DriftNodeRepository(db);
    final space = await nodeRepo.createSpace('廚房', TemplateType.fridge);
    addTearDown(() => disposeTreeBeforeClose(tester));

    await pumpApp(tester, db: db);
    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_tile_export')));
    await tester.pumpAndSettle();

    const csv =
        'name,quantity,expiry_date\n'
        '鮮奶,2,2026-03-01\n'
        '壞資料,-1,2026-03-01\n';
    await tester.enterText(find.byKey(const Key('csv_input_field')), csv);
    await tester.tap(find.byKey(const Key('csv_preview_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('csv_preview_summary')), findsOneWidget);
    expect(find.textContaining('有效資料：1 列｜錯誤：1 列'), findsOneWidget);
    expect(find.textContaining('第 3 列'), findsOneWidget);

    await tester.tap(find.byKey(const Key('csv_commit_import_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('已匯入 1 筆物品（略過 1 筆錯誤列）'), findsOneWidget);
    final items = await (db.select(
      db.items,
    )..where((t) => t.nodeId.equals(space.id) & t.deletedAt.isNull())).get();
    expect(items.length, 1);
    expect(items.first.name, '鮮奶');
  });

  testWidgets('ExportImportPage 支援合併重複物品確認流程', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = createTestDatabase();
    final nodeRepo = DriftNodeRepository(db);
    final space = await nodeRepo.createSpace('儲藏室', TemplateType.pantry);
    final itemRepo = DriftItemRepository(db);
    await itemRepo.createItem(
      nodeId: space.id,
      name: '電池 A',
      firstLot: const LotDraft(quantity: 2),
    );
    await itemRepo.createItem(
      nodeId: space.id,
      name: '電池 B',
      firstLot: const LotDraft(quantity: 3),
    );
    addTearDown(() => disposeTreeBeforeClose(tester));

    await pumpApp(tester, db: db);
    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings_tile_export')));
    await tester.pumpAndSettle();

    // 選擇保留「電池 A」
    await tester.tap(find.byKey(const Key('merge_keep_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('電池 A').last);
    await tester.pumpAndSettle();

    // 選擇併入「電池 B」
    await tester.tap(find.byKey(const Key('merge_source_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('電池 B').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('merge_items_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merge_confirm_dialog')), findsOneWidget);

    await tester.tap(find.byKey(const Key('merge_confirm_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('已合併物品（轉移批次 1 筆'), findsOneWidget);
    final remaining = await (db.select(
      db.items,
    )..where((t) => t.nodeId.equals(space.id) & t.deletedAt.isNull())).get();
    expect(remaining.length, 1);
    expect(remaining.first.name, '電池 A');
    final lots = await (db.select(
      db.itemLots,
    )..where((t) => t.itemId.equals(remaining.first.id))).get();
    final totalQty = lots.fold<double>(0, (sum, lot) => sum + lot.quantity);
    expect(totalQty, 5);
  });
}
