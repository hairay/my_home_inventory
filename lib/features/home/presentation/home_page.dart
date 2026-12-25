import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/features/home/application/home_actions_provider.dart';
import 'package:my_home_inventory/features/home/application/home_providers.dart';
import 'package:my_home_inventory/features/home/presentation/due_lot_card.dart';
import 'package:my_home_inventory/features/home/presentation/low_stock_card.dart';
import 'package:my_home_inventory/features/items/application/item_error_messages.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';

/// 首頁（今日動態）— PRD §3 頁面 1：頂部可點擊搜尋列（導向 `/search`；
/// 系統鍵盤語音入口由輸入法的語音輸入提供）＋今日待辦區（已過期／
/// 快到期／低庫存卡片；過期／快到期卡片支援左滑「用完」、右滑「明天
/// 再提醒」，皆附 5 秒 Undo）。「最近瀏覽與快速新增範本」不在 P2-4
/// 範圍（計畫中延後）。
///
/// 資料一律經 application 層 provider（`dueLotCardsProvider` /
/// `lowStockItemsProvider`），「今天」取自 `todayProvider`（注入時鐘）。
/// HomePage 維持 StatefulWidget：Widget Test 依賴 [HomePageState] 的
/// State 身分驗證分頁切換（StatefulShellRoute.indexedStack 的保證）。
final class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => HomePageState();
}

/// 暴露給測試驗證 State 身分用。
final class HomePageState extends ConsumerState<HomePage> {
  @override
  Widget build(BuildContext context) {
    // 動作失敗（滑動「用完」／「明天再提醒」與其 Undo）一律以 SnackBar
    // 呈現，不靜默。
    ref.listen(homeActionsProvider, (
      AsyncValue<void>? previous,
      AsyncValue<void> next,
    ) {
      next.whenOrNull(
        error: (Object error, StackTrace stackTrace) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(itemActionErrorMessage(error))),
          );
        },
      );
    });

    final AsyncValue<List<DueLotCard>> dueAsync = ref.watch(
      dueLotCardsProvider,
    );
    final AsyncValue<List<LowStockItem>> lowAsync = ref.watch(
      lowStockItemsProvider,
    );
    final DateTime today = ref.watch(todayProvider);

    final List<DueLotCard> dueCards = dueAsync.value ?? const <DueLotCard>[];
    final List<LowStockItem> lowStockItems =
        lowAsync.value ?? const <LowStockItem>[];
    final List<DueLotCard> expiredCards = dueCards
        .where((DueLotCard card) => card.kind == DueKind.expired)
        .toList(growable: false);
    final List<DueLotCard> expiringCards = dueCards
        .where((DueLotCard card) => card.kind == DueKind.expiringSoon)
        .toList(growable: false);

    final bool loading = dueAsync.isLoading || lowAsync.isLoading;
    final bool hasError = dueAsync.hasError || lowAsync.hasError;
    final bool allEmpty = dueCards.isEmpty && lowStockItems.isEmpty;

    return Scaffold(
      appBar: AppBar(title: const Text('首頁')),
      body: SlidableAutoCloseBehavior(
        // 同組的 Slidable（groupTag: 'home_due_cards'）互斥展開：開啟
        // 一張即收合其他；closeWhenTapped 讓「點另一張卡」先收合已
        // 展開卡。捲動時的收合由 Slidable.closeOnScroll（預設 true）。
        child: ListView(
          key: const Key('home_body'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: <Widget>[
            const _SearchBar(),
            if (loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (hasError)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text('載入待辦失敗', key: Key('home_error_state')),
                ),
              )
            else if (allEmpty)
              const _OverallEmptyState()
            else ...<Widget>[
              _SectionHeader(
                sectionKey: const Key('home_section_expired'),
                label: '已過期 (${expiredCards.length})',
              ),
              if (expiredCards.isEmpty)
                const _SectionEmpty(
                  emptyKey: Key('home_expired_empty'),
                  label: '沒有過期物品',
                )
              else
                for (final DueLotCard card in expiredCards)
                  DueLotTile(card: card, now: today),
              _SectionHeader(
                sectionKey: const Key('home_section_expiring'),
                label: '快到期 (${expiringCards.length})',
              ),
              if (expiringCards.isEmpty)
                const _SectionEmpty(
                  emptyKey: Key('home_expiring_empty'),
                  label: '沒有即將到期的物品',
                )
              else
                for (final DueLotCard card in expiringCards)
                  DueLotTile(card: card, now: today),
              _SectionHeader(
                sectionKey: const Key('home_section_low_stock'),
                label: '低庫存 (${lowStockItems.length})',
              ),
              if (lowStockItems.isEmpty)
                const _SectionEmpty(
                  emptyKey: Key('home_low_stock_empty'),
                  label: '庫存充足',
                )
              else
                for (final LowStockItem lowStockItem in lowStockItems)
                  LowStockCard(lowStockItem: lowStockItem),
            ],
          ],
        ),
      ),
    );
  }
}

/// 頂部搜尋列入口：提示文字＋搜尋圖示，點擊導向 `/search` 分頁
/// （系統鍵盤語音入口由輸入法的語音輸入提供，本頁僅作入口）。
final class _SearchBar extends StatelessWidget {
  const _SearchBar();

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: colors.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: InkWell(
        key: const Key('home_search_bar'),
        onTap: () => context.go('/search'),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.search_outlined,
                size: 22,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Text(
                '搜尋物品、位置或標籤',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 區塊標題（含計數）。
final class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.sectionKey, required this.label});

  final Key sectionKey;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(
        label,
        key: sectionKey,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
    );
  }
}

/// 區塊空狀態文案。
final class _SectionEmpty extends StatelessWidget {
  const _SectionEmpty({required this.emptyKey, required this.label});

  final Key emptyKey;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        label,
        key: emptyKey,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// 全部為空時的整體空狀態。
final class _OverallEmptyState extends StatelessWidget {
  const _OverallEmptyState();

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        key: const Key('home_empty_state'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 48),
            child: Icon(
              Icons.wb_sunny_outlined,
              size: 48,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '目前沒有待辦事項',
            key: const Key('home_empty_title'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '庫存與效期都正常，去逛逛你的空間吧',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
