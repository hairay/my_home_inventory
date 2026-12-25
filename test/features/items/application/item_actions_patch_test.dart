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
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/item_patch.dart';
import 'package:my_home_inventory/features/items/domain/lot_patch.dart';
import 'package:my_home_inventory/features/items/domain/item_repository.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// ItemActionsNotifier 新動作（patchItem／updateLot／confirmLotExpiry／
/// moveItem／softDeleteItem）的成功與失敗路徑（沿用 node_actions 測試
/// 模式：回傳值＋state＋FlutterError.reportError 上報）。
final DateTime _t0 = DateTime.utc(2026, 1, 1, 12, 0);

ProviderContainer _createContainer(AppDatabase db) {
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[databaseProvider.overrideWithValue(db)],
  );
  addTearDown(container.dispose);
  return container;
}

Future<String> _createSpace(AppDatabase db, String name) async {
  return (await DriftNodeRepository(
    db,
    clock: FixedClock(_t0),
  ).createSpace(name, TemplateType.custom)).id;
}

void main() {
  test('patchItem 成功：回傳 true、欄位更新、state 為 AsyncData', () async {
    final db = createTestDatabase();
    final String spaceId = await _createSpace(db, '書房');
    final ProviderContainer container = _createContainer(db);
    final ItemActionsNotifier notifier = container.read(
      itemActionsProvider.notifier,
    );
    final Item item = (await notifier.createItem(
      nodeId: spaceId,
      name: '相機',
      notes: '原筆記',
    ))!;

    final bool ok = await notifier.patchItem(
      item.id,
      const ItemPatch(unit: Value('台'), notes: Value<String?>(null)),
    );

    expect(ok, isTrue);
    expect(container.read(itemActionsProvider), isA<AsyncData<void>>());
    final Item? row = await (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(item.id))).getSingleOrNull();
    expect(row!.unit, '台');
    expect(row.notes, isNull);
  });

  test('patchItem 失敗（名稱空白）→ 回傳 false、state 為 AsyncError 且上報', () async {
    final db = createTestDatabase();
    final String spaceId = await _createSpace(db, '書房');
    final ProviderContainer container = _createContainer(db);
    final ItemActionsNotifier notifier = container.read(
      itemActionsProvider.notifier,
    );
    final Item item = (await notifier.createItem(nodeId: spaceId, name: '相機'))!;

    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final bool ok = await notifier.patchItem(
      item.id,
      const ItemPatch(name: Value('   ')),
    );

    expect(ok, isFalse);
    final AsyncValue<void> state = container.read(itemActionsProvider);
    expect(state, isA<AsyncError<void>>());
    expect(state.error, isA<ArgumentError>());
    expect(reported, hasLength(1));
    expect(reported.single.library, 'item_actions');
  });

  test('updateLot 成功改單價；負單價失敗 → false + AsyncError', () async {
    final db = createTestDatabase();
    final String spaceId = await _createSpace(db, '書房');
    final ProviderContainer container = _createContainer(db);
    final ItemActionsNotifier notifier = container.read(
      itemActionsProvider.notifier,
    );
    final Item item = (await notifier.createItem(nodeId: spaceId, name: '鮮奶'))!;
    final ItemRepository repo = container.read(itemRepositoryProvider);
    final ItemLot lot = await repo.addLot(item.id, quantity: 2, price: 49);

    final bool ok = await notifier.updateLot(
      lot.id,
      const LotPatch(price: Value(59.5)),
    );
    expect(ok, isTrue);

    final bool rejected = await notifier.updateLot(
      lot.id,
      const LotPatch(price: Value(-1)),
    );
    expect(rejected, isFalse);
    expect(container.read(itemActionsProvider), isA<AsyncError<void>>());
    // 單價維持上次成功的值。
    final ItemLot? row = await (db.select(
      db.itemLots,
    )..where((tbl) => tbl.id.equals(lot.id))).getSingleOrNull();
    expect(row!.price, 59.5);
  });

  test('confirmLotExpiry 成功：旗標歸 false', () async {
    final db = createTestDatabase();
    final String spaceId = await _createSpace(db, '書房');
    final ProviderContainer container = _createContainer(db);
    final ItemActionsNotifier notifier = container.read(
      itemActionsProvider.notifier,
    );
    final Item item = (await notifier.createItem(nodeId: spaceId, name: '鮮奶'))!;
    final ItemRepository repo = container.read(itemRepositoryProvider);
    final ItemLot lot = await repo.addLot(item.id, expiryNeedsConfirm: true);

    final bool ok = await notifier.confirmLotExpiry(lot.id);

    expect(ok, isTrue);
    final ItemLot? row = await (db.select(
      db.itemLots,
    )..where((tbl) => tbl.id.equals(lot.id))).getSingleOrNull();
    expect(row!.expiryNeedsConfirm, isFalse);
  });

  test('moveItem 成功：node_id 改變；目標不存在 → false 且位置不變', () async {
    final db = createTestDatabase();
    final String spaceId = await _createSpace(db, '書房');
    final String otherId = await _createSpace(db, '客廳');
    final ProviderContainer container = _createContainer(db);
    final ItemActionsNotifier notifier = container.read(
      itemActionsProvider.notifier,
    );
    final Item item = (await notifier.createItem(nodeId: spaceId, name: '相機'))!;

    final bool ok = await notifier.moveItem(item.id, otherId);
    expect(ok, isTrue);
    final Item? row = await (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(item.id))).getSingleOrNull();
    expect(row!.nodeId, otherId);

    // 目標不存在：EntityNotFoundException 經 reportError 上報（先安裝
    // 收集器，避免測試環境把上報視為未預期錯誤）。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final bool failed = await notifier.moveItem(item.id, 'ghost');
    expect(failed, isFalse);
    final AsyncValue<void> state = container.read(itemActionsProvider);
    expect(state, isA<AsyncError<void>>());
    expect(state.error, isA<EntityNotFoundException>());
    expect(reported, hasLength(1));
    expect(reported.single.library, 'item_actions');
    // 搬移失敗後位置不變。
    final Item? after = await (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(item.id))).getSingleOrNull();
    expect(after!.nodeId, otherId);
  });

  test('softDeleteItem 成功：物品與批次 deleted_at 已設；重複刪除 → false', () async {
    final db = createTestDatabase();
    final String spaceId = await _createSpace(db, '書房');
    final ProviderContainer container = _createContainer(db);
    final ItemActionsNotifier notifier = container.read(
      itemActionsProvider.notifier,
    );
    final Item item = (await notifier.createItem(nodeId: spaceId, name: '相機'))!;
    final ItemRepository repo = container.read(itemRepositoryProvider);
    final ItemLot lot = await repo.addLot(item.id, quantity: 2);

    final bool ok = await notifier.softDeleteItem(item.id);
    expect(ok, isTrue);
    final Item? row = await (db.select(
      db.items,
    )..where((tbl) => tbl.id.equals(item.id))).getSingleOrNull();
    expect(row!.deletedAt, isNotNull);
    final ItemLot? lotRow = await (db.select(
      db.itemLots,
    )..where((tbl) => tbl.id.equals(lot.id))).getSingleOrNull();
    expect(lotRow!.deletedAt, isNotNull);

    // 重複刪除：例外經 reportError 上報（先安裝收集器）。
    final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
    final FlutterExceptionHandler? original = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      reported.add(details);
    };
    addTearDown(() => FlutterError.onError = original);

    final bool again = await notifier.softDeleteItem(item.id);
    expect(again, isFalse);
    expect(container.read(itemActionsProvider), isA<AsyncError<void>>());
    expect(reported, hasLength(1));
  });
}
