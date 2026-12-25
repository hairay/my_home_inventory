import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_badge.dart';
import 'package:my_home_inventory/features/search/domain/search_hit.dart';

/// 搜尋結果列（PRD §3 頁面 7）：名稱、位置麵包屑、總量與到期徽章；
/// 點擊導向物品詳情頁 `/items/<id>`。
///
/// 到期徽章以**物品自訂提醒門檻**計算（[SearchHit.remindDaysBefore]；
/// 未設定時由 `expiryStatusForItem` 退回預設門檻），與「快到期」篩選
/// 的判定一致（審查 B）。
final class SearchHitTile extends StatelessWidget {
  const SearchHitTile({super.key, required this.hit, required this.now});

  final SearchHit hit;

  /// 「今天」（注入時鐘，與 `searchResultsProvider` 同源）。
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final ExpiryStatus status = expiryStatusForItem(
      expiryDate: hit.earliestExpiry,
      now: now,
      itemRemindDaysBefore: hit.remindDaysBefore,
    );
    return ListTile(
      key: Key('search_hit_${hit.itemId}'),
      title: Text(hit.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        hit.locationPath.isEmpty ? '位置未同步' : hit.locationPath,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '${formatQuantity(hit.totalQuantity)} 件',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          ExpiryBadge(status: status, now: now, expiryDate: hit.earliestExpiry),
        ],
      ),
      onTap: () => context.push('/items/${hit.itemId}'),
    );
  }
}
