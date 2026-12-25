import 'package:flutter_riverpod/flutter_riverpod.dart';
// `Override` 自 Riverpod 3.5 起改由 misc.dart 匯出。
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/utils/clock.dart';
import 'package:my_home_inventory/features/search/application/search_providers.dart';
import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/search/domain/search_repository.dart';

import '../../../helpers/fixed_clock.dart';

/// 記錄呼叫次數與參數的假 repository（不查 DB）。
final class _RecordingSearchRepository implements SearchRepository {
  int watchWithFilterCalls = 0;
  final List<({String query, ItemFilter filter, DateTime now})> calls =
      <({String query, ItemFilter filter, DateTime now})>[];

  @override
  Future<List<SearchHit>> search(String rawQuery) async {
    return const <SearchHit>[];
  }

  @override
  Stream<List<SearchHit>> watchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    watchWithFilterCalls++;
    calls.add((query: rawQuery, filter: filter, now: now));
    return Stream<List<SearchHit>>.value(<SearchHit>[
      SearchHit(
        itemId: 'hit-$watchWithFilterCalls',
        name: 'result-$watchWithFilterCalls',
        nodeId: 'node-1',
        locationPath: '客廳',
      ),
    ]);
  }

  @override
  Future<List<SearchHit>> searchWithFilter(
    String rawQuery,
    ItemFilter filter, {
    required DateTime now,
  }) {
    return watchWithFilter(rawQuery, filter, now: now).first;
  }

  @override
  Future<void> rebuildItemsFts() async {}
}

/// 可替換的時鐘來源：`clockProvider` 經此 provider 間接取得，改寫 state
/// 即觸發 clockProvider 與下游 provider（searchResultsProvider）重算。
final clockDelegateProvider = NotifierProvider<ClockDelegateNotifier, Clock>(
  ClockDelegateNotifier.new,
);

final class ClockDelegateNotifier extends Notifier<Clock> {
  @override
  Clock build() => FixedClock(DateTime.utc(2026, 1, 15, 8, 30));

  void setClock(Clock clock) {
    state = clock;
  }
}

void main() {
  test(
    'searchResultsProvider：空白查詢且無篩選不觸發 repository；查詢／篩選／時鐘變動時重新訂閱',
    () async {
      final _RecordingSearchRepository repo = _RecordingSearchRepository();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          clockProvider.overrideWith(
            (Ref ref) => ref.watch(clockDelegateProvider),
          ),
          searchRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      // 保持監聽，使 autoDispose provider 在狀態變動時重算。
      final ProviderSubscription<AsyncValue<List<SearchHit>>> subscription =
          container.listen(searchResultsProvider, (_, _) {});
      addTearDown(subscription.close);

      // 1) 初始：空查詢＋無篩選 → 空清單，repository 未被呼叫（不查 DB）。
      expect(await container.read(searchResultsProvider.future), isEmpty);
      expect(repo.watchWithFilterCalls, 0);

      // 2) 設定查詢（含空白，trim 後儲存）→ 重新訂閱；帶入 trim 後查詢、
      //    預設篩選與注入時鐘的時間。
      container.read(searchQueryProvider.notifier).setQuery('  護照  ');
      final List<SearchHit> first = await container.read(
        searchResultsProvider.future,
      );
      expect(repo.watchWithFilterCalls, 1);
      expect(repo.calls.single.query, '護照');
      expect(repo.calls.single.filter, const ItemFilter());
      expect(repo.calls.single.now, DateTime.utc(2026, 1, 15, 8, 30));
      expect(first.single.itemId, 'hit-1');

      // 3) 篩選變動 → 重新訂閱（查詢維持）。
      container.read(itemFilterProvider.notifier).toggleLowStock();
      final List<SearchHit> second = await container.read(
        searchResultsProvider.future,
      );
      expect(repo.watchWithFilterCalls, 2);
      expect(repo.calls.last.query, '護照');
      expect(repo.calls.last.filter.lowStockOnly, isTrue);
      expect(second.single.itemId, 'hit-2');

      // 4) 時鐘變動 → 重新訂閱，帶入新的「今天」。
      container
          .read(clockDelegateProvider.notifier)
          .setClock(FixedClock(DateTime.utc(2026, 2, 1, 9, 0)));
      final List<SearchHit> third = await container.read(
        searchResultsProvider.future,
      );
      expect(repo.watchWithFilterCalls, 3);
      expect(repo.calls.last.now, DateTime.utc(2026, 2, 1, 9, 0));
      expect(third.single.itemId, 'hit-3');

      // 5) 篩選變動（標籤）→ 重新訂閱。
      container.read(itemFilterProvider.notifier).toggleTag('t1');
      await container.read(searchResultsProvider.future);
      expect(repo.watchWithFilterCalls, 4);
      expect(repo.calls.last.filter.tagIds, <String>{'t1'});

      // 6) 查詢與篩選皆清空 → 回空清單且不再觸發 repository。
      container.read(searchQueryProvider.notifier).setQuery('   ');
      container.read(itemFilterProvider.notifier).clear();
      expect(await container.read(searchResultsProvider.future), isEmpty);
      expect(repo.watchWithFilterCalls, 4);
    },
  );

  test('searchQueryProvider / itemFilterNotifier 的狀態操作', () {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(searchQueryProvider), '');
    container.read(searchQueryProvider.notifier).setQuery('  電池 ');
    expect(container.read(searchQueryProvider), '電池');
    container.read(searchQueryProvider.notifier).setQuery('   ');
    expect(container.read(searchQueryProvider), '');

    expect(container.read(itemFilterProvider), const ItemFilter());
    final ItemFilterNotifier notifier = container.read(
      itemFilterProvider.notifier,
    );
    notifier.setExpiry(ExpiryFilter.expiringSoon);
    expect(
      container.read(itemFilterProvider).expiry,
      ExpiryFilter.expiringSoon,
    );
    notifier.toggleTag('t1');
    expect(container.read(itemFilterProvider).tagIds, <String>{'t1'});
    // 重複 toggle 移除。
    notifier.toggleTag('t1');
    expect(container.read(itemFilterProvider).tagIds, isEmpty);
    notifier.setLocation('node-1');
    expect(container.read(itemFilterProvider).locationNodeId, 'node-1');
    notifier.toggleLowStock();
    expect(container.read(itemFilterProvider).lowStockOnly, isTrue);
    expect(container.read(itemFilterProvider).activeConditionCount, 3);
    notifier.clear();
    expect(container.read(itemFilterProvider), const ItemFilter());
  });
}
