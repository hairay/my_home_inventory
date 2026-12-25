import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';

/// 首頁待辦的低庫存卡片（US-03）：物品名稱、「剩 X / 低於 Y」與位置；
/// 點擊導向物品詳情。**無滑動動作**（過期／快到期卡片才有滑動手勢）。
final class LowStockCard extends StatelessWidget {
  const LowStockCard({super.key, required this.lowStockItem});

  /// 低庫存資料（物品、總量、門檻、位置）。
  final LowStockItem lowStockItem;

  @override
  Widget build(BuildContext context) {
    final LowStockItem data = lowStockItem;
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      key: Key('low_stock_card_${data.item.id}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        onTap: () => context.push('/items/${data.item.id}'),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                data.item.name,
                key: Key('low_stock_name_${data.item.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '剩 ${formatQuantity(data.totalQuantity)} / '
                '低於 ${formatQuantity(data.minQuantity)}',
                key: Key('low_stock_quantity_${data.item.id}'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
              if (data.locationPath?.isNotEmpty ?? false) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  data.locationPath!,
                  key: Key('low_stock_location_${data.item.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
