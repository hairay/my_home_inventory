import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/items/presentation/item_tile.dart';

/// 物品網格視圖（PRD §3.3）：物品卡（名稱、總量、到期徽章、圖片佔位
/// 圖示），點擊卡片導向 `/items/<id>`。內嵌於容器內容頁的可捲動清單，
/// 自身不捲動（shrinkWrap + NeverScrollable）。
final class ItemGridView extends ConsumerWidget {
  const ItemGridView({super.key, required this.summaries, required this.now});

  /// 已排序的物品彙整。
  final List<ItemSummary> summaries;

  /// 「今天」（注入以便測試與領域邏輯一致）。
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GridView.count(
      key: const Key('item_grid_view'),
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 1.4,
      padding: EdgeInsets.zero,
      children: <Widget>[
        for (final ItemSummary summary in summaries)
          ItemTile(summary: summary, now: now, variant: ItemTileVariant.grid),
      ],
    );
  }
}
