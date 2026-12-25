import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/home/application/home_actions_provider.dart';
import 'package:my_home_inventory/features/home/application/home_providers.dart'
    show todayProvider;
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// HomeActionsNotifier（首頁待辦動作）的成功與失敗路徑：左滑用完與
/// Undo、右滑明天再提醒與 Undo。沿用 node_actions／item_actions 測試
/// 模式（回傳值＋state＋FlutterError.reportError 上報）。
void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 15, 8, 30);

  late AppDatabase db;
  late DriftItemRepository itemRepo;

  ProviderContainer createContainer() {
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(FixedClock(t0)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<ItemLot> seedLot() async {
    final DriftNodeRepository nodes = DriftNodeRepository(
      db,
      clock: FixedClock(t0),
    );
    final Node space = await nodes.createSpace('客廳', TemplateType.custom);
    final Item milk = await itemRepo.createItem(nodeId: space.id, name: '鮮奶');
    return itemRepo.addLot(
      milk.id,
      quantity: 2,
      expiryDate: DateTime.utc(2026, 1, 14),
    );
  }

  Future<List<InventoryLog>> logsOf(String itemId) {
    return (db.select(db.inventoryLogs)
          ..where((tbl) => tbl.itemId.equals(itemId))
          ..orderBy([
            (tbl) => OrderingTerm.asc(tbl.createdAt),
            (tbl) => OrderingTerm.asc(tbl.rowId),
          ]))
        .get();
  }

  /// 攔截 `FlutterError.reportError`（動作失敗時 notifier 的上報管道），
  /// 避免預設 handler 把錯誤明細傾印到測試輸出。
  void captureFlutterErrors(List<FlutterErrorDetails> reported) {
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);
  }

  setUp(() {
    db = createTestDatabase();
    itemRepo = DriftItemRepository(db, clock: FixedClock(t0));
  });

  test('consumeLotAll 成功：回傳異動、僅該批次歸 0、寫 CONSUME log', () async {
    final ItemLot lot = await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );

    final QuantityChange? change = await notifier.consumeLotAll(lot.id);

    expect(change, isNotNull);
    expect(change!.lotId, lot.id);
    expect(change.previousQuantity, 2);
    expect(change.newQuantity, 0);
    expect(container.read(homeActionsProvider), isA<AsyncData<void>>());
    final ItemLot row = (await itemRepo.getLot(lot.id))!;
    expect(row.quantity, 0);
    final List<InventoryLog> consumeLogs = (await logsOf(lot.itemId))
        .where((InventoryLog log) => log.actionType == 'CONSUME')
        .toList();
    expect(consumeLogs.last.lotId, lot.id);
    expect(consumeLogs.last.quantityDelta, -2);
  });

  test('consumeLotAll 失敗（批次不存在）→ null + AsyncError 且上報', () async {
    await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );

    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    captureFlutterErrors(reported);

    final QuantityChange? change = await notifier.consumeLotAll('no-such-lot');

    expect(change, isNull);
    final AsyncValue<void> state = container.read(homeActionsProvider);
    expect(state, isA<AsyncError<void>>());
    expect(state.error, isA<EntityNotFoundException>());
    expect(reported, hasLength(1));
    expect(reported.single.library, 'home_actions');
  });

  test('undoConsume 成功：數量還原、寫 note undo 的 ADJUST log', () async {
    final ItemLot lot = await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );
    final QuantityChange change = (await notifier.consumeLotAll(lot.id))!;

    final bool undone = await notifier.undoConsume(change);

    expect(undone, isTrue);
    final ItemLot row = (await itemRepo.getLot(lot.id))!;
    expect(row.quantity, 2);
    final List<InventoryLog> undoLogs = (await logsOf(lot.itemId))
        .where((InventoryLog log) {
          return log.actionType == 'ADJUST' && log.note == 'undo';
        })
        .toList();
    expect(undoLogs, hasLength(1));
    expect(undoLogs.single.lotId, lot.id);
    expect(undoLogs.single.quantityDelta, 2);
  });

  test('undoConsume 失敗（批次不存在）→ false + AsyncError', () async {
    await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    captureFlutterErrors(reported);

    final bool undone = await notifier.undoConsume(
      const QuantityChange(
        lotId: 'no-such-lot',
        previousQuantity: 2,
        newQuantity: 0,
      ),
    );

    expect(undone, isFalse);
    expect(container.read(homeActionsProvider), isA<AsyncError<void>>());
    expect(reported.single.library, 'home_actions');
  });

  test('snoozeTomorrow 成功：snooze_until 為明天（固定時鐘）、UPDATE log', () async {
    final ItemLot lot = await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );

    final bool snoozed = await notifier.snoozeTomorrow(lot.id);

    expect(snoozed, isTrue);
    // 今天 = 2026-01-15（FixedClock）→ 明天 = 2026-01-16。
    final ItemLot row = (await itemRepo.getLot(lot.id))!;
    expect(row.snoozeUntil, '2026-01-16');
    final List<InventoryLog> updates = (await logsOf(lot.itemId))
        .where((InventoryLog log) => log.actionType == 'UPDATE')
        .toList();
    expect(updates.last.note, 'snooze_until=2026-01-16');
  });

  test('snoozeTomorrow 失敗（批次不存在）→ false + AsyncError', () async {
    await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    captureFlutterErrors(reported);

    final bool snoozed = await notifier.snoozeTomorrow('no-such-lot');

    expect(snoozed, isFalse);
    expect(container.read(homeActionsProvider), isA<AsyncError<void>>());
    expect(reported.single.library, 'home_actions');
  });

  group('本地日曆日（calendarDate）邊界', () {
    /// 以「本地時間」的 [clock] 建立 container，驗證今天與「明天再提醒」
    /// 不受 `toUtc()` 截斷影響（跨日時刻也以本地日曆判定）。
    ProviderContainer createLocalClockContainer(FixedClock clock) {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(clock),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('本地 23:30 → 今天 2026-01-15（保留本地旗標）、明天 2026-01-16', () async {
      final ItemLot lot = await seedLot();
      final ProviderContainer container = createLocalClockContainer(
        FixedClock(DateTime(2026, 1, 15, 23, 30)),
      );

      // 今天：本地日曆日（isUtc 旗標與時鐘回傳一致，未經 toUtc 位移）。
      final DateTime today = container.read(todayProvider);
      expect(today.isUtc, isFalse);
      expect(today.year, 2026);
      expect(today.month, 1);
      expect(today.day, 15);

      final bool snoozed = await container
          .read(homeActionsProvider.notifier)
          .snoozeTomorrow(lot.id);
      expect(snoozed, isTrue);
      final ItemLot row = (await itemRepo.getLot(lot.id))!;
      expect(row.snoozeUntil, '2026-01-16');
    });

    test('跨月：本地 1/31 23:59 → 明天 2026-02-01', () async {
      final ItemLot lot = await seedLot();
      final ProviderContainer container = createLocalClockContainer(
        FixedClock(DateTime(2026, 1, 31, 23, 59)),
      );

      final bool snoozed = await container
          .read(homeActionsProvider.notifier)
          .snoozeTomorrow(lot.id);
      expect(snoozed, isTrue);
      final ItemLot row = (await itemRepo.getLot(lot.id))!;
      expect(row.snoozeUntil, '2026-02-01');
    });

    test('跨年：本地 2026/12/31 23:59 → 明天 2027-01-01', () async {
      final ItemLot lot = await seedLot();
      final ProviderContainer container = createLocalClockContainer(
        FixedClock(DateTime(2026, 12, 31, 23, 59)),
      );

      final bool snoozed = await container
          .read(homeActionsProvider.notifier)
          .snoozeTomorrow(lot.id);
      expect(snoozed, isTrue);
      final ItemLot row = (await itemRepo.getLot(lot.id))!;
      expect(row.snoozeUntil, '2027-01-01');
    });
  });

  test('undoSnooze 成功：snooze_until 清為 null、UPDATE log clear_snooze', () async {
    final ItemLot lot = await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );
    expect(await notifier.snoozeTomorrow(lot.id), isTrue);

    final bool undone = await notifier.undoSnooze(lot.id);

    expect(undone, isTrue);
    final ItemLot row = (await itemRepo.getLot(lot.id))!;
    expect(row.snoozeUntil, isNull);
    final List<InventoryLog> updates = (await logsOf(lot.itemId))
        .where((InventoryLog log) => log.actionType == 'UPDATE')
        .toList();
    expect(updates.last.note, 'clear_snooze');
  });

  test('動作進行中再次 consumeLotAll → 第二次回傳 null 且不重複寫入', () async {
    final ItemLot lot = await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );

    // 第一個呼叫的同步段（旗標檢查→設旗標→發動查詢）先執行完畢，
    // 第二個呼叫落於進行中 → 直接回傳 null。
    final Future<QuantityChange?> first = notifier.consumeLotAll(lot.id);
    final Future<QuantityChange?> second = notifier.consumeLotAll(lot.id);

    expect(await first, isNotNull);
    expect(await second, isNull);
    // 僅一筆 CONSUME log（第二次未執行）。
    final List<InventoryLog> consumeLogs = (await logsOf(lot.itemId))
        .where((InventoryLog log) => log.actionType == 'CONSUME')
        .toList();
    expect(consumeLogs, hasLength(1));
    // 進行中的動作完成後 state 正常收斂為 AsyncData。
    expect(container.read(homeActionsProvider), isA<AsyncData<void>>());
  });

  test('動作進行中再次 snoozeTomorrow → 第二次回傳 false 且不重複寫入', () async {
    final ItemLot lot = await seedLot();
    final ProviderContainer container = createContainer();
    final HomeActionsNotifier notifier = container.read(
      homeActionsProvider.notifier,
    );

    final Future<bool> first = notifier.snoozeTomorrow(lot.id);
    final Future<bool> second = notifier.snoozeTomorrow(lot.id);

    expect(await first, isTrue);
    expect(await second, isFalse);
    // 僅一筆 UPDATE log。
    final List<InventoryLog> updates = (await logsOf(lot.itemId))
        .where((InventoryLog log) => log.actionType == 'UPDATE')
        .toList();
    expect(updates, hasLength(1));
    expect(updates.single.note, 'snooze_until=2026-01-16');
    expect(container.read(homeActionsProvider), isA<AsyncData<void>>());
  });
}
