import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/spaces/application/container_providers.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// `sortedItemSummariesProvider` 的四種排序（name／expiry／quantity／
/// updatedAt），含無到期日排最後與同名的穩定順序。
void main() {
  final DateTime base = DateTime.utc(2026, 1, 15, 8, 30);

  late AppDatabase db;
  late ProviderContainer container;
  late Node space;
  late Item apple; // 蘋果：qty 1、expiry 2026-06-01、t(base)
  late Item banana; // 香蕉：qty 5→無批次、無到期日、t(base+1d)
  late Item cherry; // 櫻桃：qty 3、expiry 2026-03-01、t(base+2d)

  setUp(() async {
    db = createTestDatabase();
    final DriftNodeRepository nodeRepo = DriftNodeRepository(
      db,
      clock: FixedClock(base),
    );
    space = await nodeRepo.createSpace('廚房', TemplateType.custom);

    // 各物品以不同時鐘建立，使 updated_at 可預期（新到舊排序用）。
    final DriftItemRepository repoT1 = DriftItemRepository(
      db,
      clock: FixedClock(base),
    );
    final DriftItemRepository repoT2 = DriftItemRepository(
      db,
      clock: FixedClock(base.add(const Duration(days: 1))),
    );
    final DriftItemRepository repoT3 = DriftItemRepository(
      db,
      clock: FixedClock(base.add(const Duration(days: 2))),
    );

    apple = await repoT1.createItem(nodeId: space.id, name: '蘋果');
    banana = await repoT2.createItem(nodeId: space.id, name: '香蕉');
    cherry = await repoT3.createItem(nodeId: space.id, name: '櫻桃');

    await repoT1.addLot(apple.id, expiryDate: DateTime.utc(2026, 6, 1));
    // 香蕉刻意不建批次（總量 0、無到期日）。
    await repoT1.addLot(
      cherry.id,
      quantity: 1,
      expiryDate: DateTime.utc(2026, 3, 1),
    );
    await repoT2.addLot(
      cherry.id,
      quantity: 2,
      expiryDate: DateTime.utc(2026, 3, 1),
    );

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(FixedClock(base)),
        preferencesStoreProvider.overrideWith(
          (Ref ref) async => SharedPreferencesStore(prefs),
        ),
      ],
    );
    addTearDown(container.dispose);
    // 保持訂閱（provider 為 autoDispose，read-only 不留監聽者會在 loading
    // 中被 dispose），並等 stream 首筆，避免讀到 loading。
    container.listen(
      itemSummariesProvider(space.id),
      (
        AsyncValue<List<ItemSummary>>? previous,
        AsyncValue<List<ItemSummary>> next,
      ) {},
    );
    await container.read(itemSummariesProvider(space.id).future);
  });

  Future<List<String>> sortedIds(SortMode mode) async {
    await container.read(sortModeProvider.notifier).set(mode);
    final List<ItemSummary> summaries = container
        .read(sortedItemSummariesProvider(space.id))
        .requireValue;
    return summaries.map((ItemSummary s) => s.item.id).toList();
  }

  test('name 排序：品名升冪（櫻 → 蘋 → 香，依 Unicode 碼序）', () async {
    expect(
      await sortedIds(SortMode.name),
      orderedEquals(<String>[cherry.id, apple.id, banana.id]),
    );
  });

  test('expiry 排序：最早到期在前，無到期日的香蕉排最後', () async {
    expect(
      await sortedIds(SortMode.expiry),
      orderedEquals(<String>[cherry.id, apple.id, banana.id]),
    );
  });

  test('quantity 排序：總量由大到小（櫻 3 → 蘋 1 → 香 0）', () async {
    expect(
      await sortedIds(SortMode.quantity),
      orderedEquals(<String>[cherry.id, apple.id, banana.id]),
    );
  });

  test('updatedAt 排序：由新到舊（櫻 t+2d → 香 t+1d → 蘋 t）', () async {
    expect(
      await sortedIds(SortMode.updatedAt),
      orderedEquals(<String>[cherry.id, banana.id, apple.id]),
    );
  });

  test('同名物品依 id 穩定排序', () async {
    final DriftItemRepository repo = DriftItemRepository(
      db,
      clock: FixedClock(base.add(const Duration(days: 3))),
    );
    final Item twinA = await repo.createItem(nodeId: space.id, name: '抹布');
    final Item twinB = await repo.createItem(nodeId: space.id, name: '抹布');
    final List<String> expected = <String>[twinA.id, twinB.id]..sort();

    // 香蕉（名稱排序在「抹布」之後）也在清單內；過濾出兩件抹布驗證。
    final List<String> namesOrder = await sortedIds(SortMode.name);
    final List<String> twins = namesOrder
        .where((String id) => id == twinA.id || id == twinB.id)
        .toList();
    expect(twins, orderedEquals(expected));
  });
}
