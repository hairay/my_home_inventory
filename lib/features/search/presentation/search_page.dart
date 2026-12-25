import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/features/search/application/search_providers.dart';
import 'package:my_home_inventory/features/search/domain/item_filter.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';
import 'package:my_home_inventory/features/search/presentation/filter_panel.dart';
import 'package:my_home_inventory/features/search/presentation/search_hit_tile.dart';

/// 搜尋與篩選頁（PRD §3 頁面 7、US-05；P2-5）。
///
/// * TextField 即時搜尋：UI 端以 [Timer] 做 250ms debounce（dispose 取
///   消），到期後寫入 `searchQueryProvider`；鍵盤「搜尋」送出立即查詢。
/// * 查詢與篩選條件任意組合；空查詢＋無篩選時顯示提示且不查詢資料庫。
/// * AppBar 篩選按鈕在有作用中條件時以 [Badge] 顯示條件數。
/// * 「今天」取自 `clockProvider`（注入時鐘），連同查詢與篩選一起驅動
///   `searchResultsProvider` 重算。
final class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => SearchPageState();
}

/// 暴露給測試驗證 State 身分用。
final class SearchPageState extends ConsumerState<SearchPage> {
  /// 即時搜尋 debounce 時間（鍵入停頓後才觸發查詢）。
  static const Duration _debounceDelay = Duration(milliseconds: 250);

  final TextEditingController _queryController = TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  /// TextField 每次輸入：重啟 debounce timer，停頓 [_debounceDelay] 後
  /// 才寫入 provider（避免每個鍵入字元都查詢資料庫）。
  void _onQueryChanged(String raw) {
    _debounce?.cancel();
    _debounce = Timer(_debounceDelay, () {
      ref.read(searchQueryProvider.notifier).setQuery(raw);
    });
  }

  /// 鍵盤「搜尋」送出：立即查詢（不等待 debounce）。
  void _onQuerySubmitted(String raw) {
    _debounce?.cancel();
    ref.read(searchQueryProvider.notifier).setQuery(raw);
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<SearchHit>> resultsAsync = ref.watch(
      searchResultsProvider,
    );
    final String query = ref.watch(searchQueryProvider);
    final ItemFilter filter = ref.watch(itemFilterProvider);
    final DateTime now = ref.watch(clockProvider).now();
    final int conditionCount = filter.activeConditionCount;

    return Scaffold(
      appBar: AppBar(
        title: const Text('搜尋'),
        actions: <Widget>[
          IconButton(
            key: const Key('search_filter_button'),
            tooltip: '篩選',
            onPressed: () => showSearchFilterPanel(context),
            icon: conditionCount > 0
                ? Badge(
                    key: const Key('search_filter_badge'),
                    label: Text('$conditionCount'),
                    child: const Icon(Icons.filter_list),
                  )
                : const Icon(Icons.filter_list),
          ),
        ],
      ),
      body: Column(
        key: const Key('search_body'),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              key: const Key('search_text_field'),
              controller: _queryController,
              textInputAction: TextInputAction.search,
              onChanged: _onQueryChanged,
              onSubmitted: _onQuerySubmitted,
              decoration: const InputDecoration(
                labelText: '搜尋',
                hintText: '搜尋物品、位置或標籤',
                prefixIcon: Icon(Icons.search_outlined),
                filled: true,
              ),
            ),
          ),
          Expanded(
            child: resultsAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(key: Key('search_loading')),
              ),
              error: (Object error, StackTrace stackTrace) => Center(
                child: Column(
                  key: const Key('search_error_state'),
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Text('搜尋失敗，請調整條件後重試'),
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('search_retry'),
                      onPressed: () => ref.invalidate(searchResultsProvider),
                      child: const Text('重試'),
                    ),
                  ],
                ),
              ),
              data: (List<SearchHit> hits) => _buildResults(
                hits: hits,
                query: query,
                filter: filter,
                now: now,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 結果區：無查詢無篩選 → 提示；無結果 → 空狀態（有篩選時附「清除
  /// 篩選」）；有結果 → 計數＋結果列（達上限時註明「最多顯示 100 筆」）。
  Widget _buildResults({
    required List<SearchHit> hits,
    required String query,
    required ItemFilter filter,
    required DateTime now,
  }) {
    if (query.isEmpty && !filter.isActive) {
      return const Center(
        child: Text('輸入關鍵字或設定篩選條件', key: Key('search_idle_hint')),
      );
    }
    if (hits.isEmpty) {
      return Center(
        child: Column(
          key: const Key('search_empty_state'),
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('沒有符合的物品'),
            if (filter.isActive)
              TextButton(
                key: const Key('search_clear_filters'),
                onPressed: () => ref.read(itemFilterProvider.notifier).clear(),
                child: const Text('清除篩選'),
              ),
          ],
        ),
      );
    }
    final String countLabel = hits.length >= kSearchResultLimit
        ? '共 ${hits.length} 筆（最多顯示 $kSearchResultLimit 筆）'
        : '共 ${hits.length} 筆';
    return ListView(
      key: const Key('search_result_list'),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(
            countLabel,
            key: const Key('search_result_count'),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        for (final SearchHit hit in hits) SearchHitTile(hit: hit, now: now),
      ],
    );
  }
}
