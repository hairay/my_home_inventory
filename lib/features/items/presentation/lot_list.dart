import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/items/presentation/add_lot_sheet.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_badge.dart';
import 'package:my_home_inventory/features/items/presentation/quantity_undo_snack_bar.dart';

/// 條列視圖展開後的批次清單：每批次顯示數量、到期日與效期徽章，
/// 並提供該批次的 −／＋／用完（皆回傳 [QuantityChange] 以顯示 Undo
/// SnackBar）。清單尾端提供「新增批次」入口。
final class LotList extends ConsumerWidget {
  const LotList({
    super.key,
    required this.itemId,
    required this.unit,
    required this.now,
    this.remindDaysBefore,
  });

  /// 所屬物品 id。
  final String itemId;

  /// 物品單位（未設定時顯示「件」）。
  final String? unit;

  /// 「今天」（注入以便測試與領域邏輯一致）。
  final DateTime now;

  /// 物品自訂提醒門檻；null 時效期徽章退回預設門檻。
  final int? remindDaysBefore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<ItemLot>> lotsAsync = ref.watch(
      itemLotsProvider(itemId),
    );
    return lotsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (Object error, StackTrace stackTrace) =>
          const Padding(padding: EdgeInsets.all(16), child: Text('載入批次失敗')),
      data: (List<ItemLot> lots) => Column(
        key: const Key('lot_list'),
        children: <Widget>[
          if (lots.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '尚無批次',
                key: const Key('lot_list_empty'),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (final ItemLot lot in lots)
              _LotRow(
                lot: lot,
                unit: unit,
                now: now,
                remindDaysBefore: remindDaysBefore,
              ),
          TextButton.icon(
            key: const Key('add_lot_from_list_button'),
            onPressed: () => showAddLotSheet(context, itemId: itemId),
            icon: const Icon(Icons.add),
            label: const Text('新增批次'),
          ),
        ],
      ),
    );
  }
}

/// 單一批次列：數量、到期日與效期徽章＋ −／＋／用完按鈕。
final class _LotRow extends ConsumerWidget {
  const _LotRow({
    required this.lot,
    required this.unit,
    required this.now,
    required this.remindDaysBefore,
  });

  final ItemLot lot;
  final String? unit;
  final DateTime now;
  final int? remindDaysBefore;

  Future<void> _adjust(
    BuildContext context,
    WidgetRef ref,
    double newQuantity,
  ) async {
    final QuantityChange? change = await ref
        .read(itemActionsProvider.notifier)
        .adjustLot(lot.id, newQuantity);
    if (change != null && context.mounted) {
      showQuantityChangeSnackBar(context, change: change, message: '已調整批次數量');
    }
    // 失敗：itemActionsProvider 的 AsyncError 由容器內容頁 ref.listen
    // 呈現 SnackBar，此處不重複顯示。
  }

  Future<void> _consumeAll(BuildContext context, WidgetRef ref) async {
    final QuantityChange? change = await ref
        .read(itemActionsProvider.notifier)
        .consumeLotAll(lot.id);
    if (change != null && context.mounted) {
      showQuantityChangeSnackBar(context, change: change, message: '批次已用完');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool hasStock = lot.quantity > 0;
    // M4：讀取統一走 core/utils 的 lenient 解析（壞值上報＋視為無到期日）。
    final DateTime? expiry = tryParseIsoDateLenient(lot.expiryDate);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        key: Key('lot_row_${lot.id}'),
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${formatQuantity(lot.quantity)} ${unit ?? '件'}',
                  key: Key('lot_quantity_${lot.id}'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 2),
                Row(
                  children: <Widget>[
                    Text(
                      expiry == null ? '無到期日' : formatIsoDate(expiry),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (expiry != null) ...<Widget>[
                      const SizedBox(width: 8),
                      ExpiryBadge(
                        status: expiryStatusForItem(
                          expiryDate: expiry,
                          now: now,
                          itemRemindDaysBefore: remindDaysBefore,
                        ),
                        now: now,
                        expiryDate: expiry,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            key: Key('lot_minus_${lot.id}'),
            tooltip: '扣 1 件',
            onPressed: hasStock
                ? () => _adjust(context, ref, lot.quantity - 1)
                : null,
            icon: const Icon(Icons.remove_circle_outline),
          ),
          IconButton(
            key: Key('lot_plus_${lot.id}'),
            tooltip: '加 1 件',
            onPressed: () => _adjust(context, ref, lot.quantity + 1),
            icon: const Icon(Icons.add_circle_outline),
          ),
          TextButton(
            key: Key('lot_consume_all_${lot.id}'),
            onPressed: hasStock ? () => _consumeAll(context, ref) : null,
            child: const Text('用完'),
          ),
        ],
      ),
    );
  }
}
