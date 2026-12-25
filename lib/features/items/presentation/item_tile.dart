import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_badge.dart';

/// 物品卡／列頭的呈現變體。
enum ItemTileVariant {
  /// 網格卡片：直式（佔位圖示 → 名稱 → 總量 → 到期徽章）。
  grid,

  /// 條列列頭：橫式（名稱可點導航、總量與徽章同行）。
  list,
}

/// 物品卡／列的共用外觀：名稱、總量、最早到期徽章與圖片佔位圖示。
///
/// 效期狀態以物品自訂提醒門檻（未設定時用 `kDefaultRemindDaysBefore`）
/// 計算；點擊（[onTap] 未提供時）導向 `/items/<id>`。
final class ItemTile extends StatelessWidget {
  const ItemTile({
    super.key,
    required this.summary,
    required this.now,
    this.variant = ItemTileVariant.grid,
    this.onTap,
  });

  /// 物品彙整（總量、最早到期）。
  final ItemSummary summary;

  /// 「今天」（注入以便測試與領域邏輯一致）。
  final DateTime now;

  /// 網格／條列版面變體。
  final ItemTileVariant variant;

  /// 點擊行為；未提供時導向物品詳情頁（佔位）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ItemSummary summary = this.summary;
    final DateTime now = this.now;
    final ExpiryStatus status = expiryStatusForItem(
      expiryDate: summary.earliestExpiry,
      now: now,
      itemRemindDaysBefore: summary.item.remindDaysBefore,
    );
    final Widget quantityText = Text(
      '${formatQuantity(summary.totalQuantity)} ${summary.item.unit ?? '件'}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
    final Widget badge = ExpiryBadge(
      status: status,
      now: now,
      expiryDate: summary.earliestExpiry,
    );

    if (variant == ItemTileVariant.grid) {
      return Card(
        key: Key('item_tile_${summary.item.id}'),
        child: InkWell(
          onTap: onTap ?? () => context.push('/items/${summary.item.id}'),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.image_outlined,
                  size: 26,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 6),
                Text(
                  summary.item.name,
                  key: Key('item_name_${summary.item.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                quantityText,
                const SizedBox(height: 4),
                badge,
              ],
            ),
          ),
        ),
      );
    }

    // 條列列頭：名稱獨立可點（與列的展開手勢區隔，直接導向詳情頁）；
    // 名稱僅佔實際文字寬度，其餘留白歸 [Spacer]，讓列中央的點擊仍由
    // ExpansionTile 處理（展開／收合批次）。
    return Row(
      key: Key('item_tile_${summary.item.id}'),
      children: <Widget>[
        Flexible(
          child: InkWell(
            key: Key('item_name_link_${summary.item.id}'),
            onTap: onTap ?? () => context.push('/items/${summary.item.id}'),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                summary.item.name,
                key: Key('item_name_${summary.item.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
        ),
        const Spacer(),
        const SizedBox(width: 8),
        quantityText,
        const SizedBox(width: 8),
        badge,
      ],
    );
  }
}
