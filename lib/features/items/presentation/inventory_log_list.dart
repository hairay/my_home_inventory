import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/domain/log_action_label.dart';

/// 物品詳情頁的「異動紀錄」區（PRD §3.6、US-06）：每筆 log 顯示動作
/// 標籤（zh-TW）、時間、數量差額與備註，最新在前（由
/// `itemLogsProvider` 的排序保證）。
final class InventoryLogList extends ConsumerWidget {
  const InventoryLogList({super.key, required this.itemId});

  /// 物品 id。
  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<InventoryLog>> logsAsync = ref.watch(
      itemLogsProvider(itemId),
    );
    return logsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (Object error, StackTrace stackTrace) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('載入異動紀錄失敗'),
      ),
      data: (List<InventoryLog> logs) => Column(
        key: const Key('inventory_log_list'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (logs.isEmpty)
            Text(
              '尚無異動紀錄',
              key: const Key('inventory_log_empty'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final InventoryLog log in logs) _LogRow(log: log),
        ],
      ),
    );
  }
}

/// 單筆異動紀錄列：動作標籤＋時間（＋數量差額／備註）。
final class _LogRow extends StatelessWidget {
  const _LogRow({required this.log});

  final InventoryLog log;

  /// 建立時間的 zh-TW 顯示格式（`YYYY/MM/DD HH:mm`；24 小時制補零）。
  String _formatTime(int epochMs) {
    final DateTime time = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final String month = time.month.toString().padLeft(2, '0');
    final String day = time.day.toString().padLeft(2, '0');
    final String hour = time.hour.toString().padLeft(2, '0');
    final String minute = time.minute.toString().padLeft(2, '0');
    return '${time.year}/$month/$day $hour:$minute';
  }

  /// 數量差額的顯示：正數帶 +（`+1`、`+0.5`），負數帶 −（`-1`）。
  String? _formatDelta(double? delta) {
    final double? value = delta;
    if (value == null) {
      return null;
    }
    return value >= 0
        ? '+${formatQuantity(value)}'
        : '-${formatQuantity(-value)}';
  }

  @override
  Widget build(BuildContext context) {
    final String? deltaText = _formatDelta(log.quantityDelta);
    return Padding(
      key: Key('log_row_${log.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 52,
            child: Text(
              logActionLabel(log.actionType),
              key: Key('log_action_${log.id}'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _formatTime(log.createdAt),
                  key: Key('log_time_${log.id}'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (log.note != null)
                  Text(
                    log.note!,
                    key: Key('log_note_${log.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (deltaText != null)
            Text(
              deltaText,
              key: Key('log_delta_${log.id}'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
        ],
      ),
    );
  }
}
