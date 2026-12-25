import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/items/application/item_actions_provider.dart';
import 'package:my_home_inventory/features/items/application/item_providers.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/items/presentation/add_lot_sheet.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_badge.dart';
import 'package:my_home_inventory/features/items/presentation/lot_edit_sheet.dart';
import 'package:my_home_inventory/features/items/presentation/quantity_undo_snack_bar.dart';

/// 批次清單：每批次顯示數量、到期日與效期徽章、「請確認」徽章
/// （`expiry_needs_confirm = true`，點擊即確認——PRD §6.1 OCR 結果一
/// 律待確認），並提供該批次的 −／＋／用完（皆回傳 [QuantityChange] 以
/// 顯示 Undo SnackBar）。清單尾端提供「新增批次」入口。
///
/// 單價／購買日期依 `fieldVisibilityProvider`（FieldKey `price` /
/// `purchaseDate`）顯示；[allowLotEdit] 為 true 時（物品詳情頁）每批次
/// 另提供「編輯」入口（[showLotEditSheet]）。容器內容頁沿用預設值，
/// 行為與 P2-2 相同。
final class LotList extends ConsumerWidget {
  const LotList({
    super.key,
    required this.itemId,
    required this.unit,
    required this.now,
    this.remindDaysBefore,
    this.allowLotEdit = false,
  });

  /// 所屬物品 id。
  final String itemId;

  /// 物品單位（未設定時顯示「件」）。
  final String? unit;

  /// 「今天」（注入以便測試與領域邏輯一致）。
  final DateTime now;

  /// 物品自訂提醒門檻；null 時效期徽章退回預設門檻。
  final int? remindDaysBefore;

  /// 是否提供每批次的「編輯」入口（物品詳情頁為 true）。
  final bool allowLotEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<ItemLot>> lotsAsync = ref.watch(
      itemLotsProvider(itemId),
    );
    final FieldVisibility visibility =
        ref.watch(fieldVisibilityProvider).value ?? FieldVisibility.fallback;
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
                showPrice: visibility.price,
                showPurchaseDate: visibility.purchaseDate,
                allowEdit: allowLotEdit,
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

/// 單一批次列：數量、到期日與效期徽章、「請確認」徽章、單價／購買日
/// 期（依可見性）＋ −／＋／（編輯）／用完按鈕。
final class _LotRow extends ConsumerWidget {
  const _LotRow({
    required this.lot,
    required this.unit,
    required this.now,
    required this.remindDaysBefore,
    required this.showPrice,
    required this.showPurchaseDate,
    required this.allowEdit,
  });

  final ItemLot lot;
  final String? unit;
  final DateTime now;
  final int? remindDaysBefore;
  final bool showPrice;
  final bool showPurchaseDate;
  final bool allowEdit;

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

  /// 「請確認」徽章點擊：把 `expiry_needs_confirm` 歸 0（PRD §6.1 經使
  /// 用者確認）。失敗由頁面層的 ref.listen 呈現。
  Future<void> _confirmExpiry(BuildContext context, WidgetRef ref) async {
    await ref.read(itemActionsProvider.notifier).confirmLotExpiry(lot.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool hasStock = lot.quantity > 0;
    // M4：讀取統一走 core/utils 的 lenient 解析（壞值上報＋視為無到期日）。
    final DateTime? expiry = tryParseIsoDateLenient(lot.expiryDate);
    final DateTime? purchase = tryParseIsoDateLenient(lot.purchaseDate);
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
                    if (lot.expiryNeedsConfirm) ...<Widget>[
                      const SizedBox(width: 8),
                      _ConfirmBadge(
                        lotId: lot.id,
                        onConfirm: () => _confirmExpiry(context, ref),
                      ),
                    ],
                  ],
                ),
                if (showPrice && lot.price != null)
                  Text(
                    '單價 ${formatQuantity(lot.price!)}',
                    key: Key('lot_price_${lot.id}'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (showPurchaseDate && purchase != null)
                  Text(
                    '購買 ${formatIsoDate(purchase)}',
                    key: Key('lot_purchase_${lot.id}'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (allowEdit)
            IconButton(
              key: Key('lot_edit_${lot.id}'),
              tooltip: '編輯批次',
              onPressed: () => showLotEditSheet(context, lot: lot),
              icon: const Icon(Icons.edit_outlined),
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

/// 「請確認」徽章（`expiry_needs_confirm = true`）：警示色膠囊，點擊即
/// 確認到期日（`confirmLotExpiry`）。
final class _ConfirmBadge extends StatelessWidget {
  const _ConfirmBadge({required this.lotId, required this.onConfirm});

  /// 所屬批次 id（組合測試用 Key）。
  final String lotId;

  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final Color color = const Color(0xFFEF6C00); // Material orange 800。
    return InkWell(
      key: Key('lot_confirm_badge_$lotId'),
      onTap: onConfirm,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '請確認',
          key: Key('lot_confirm_badge_text_$lotId'),
          maxLines: 1,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
        ),
      ),
    );
  }
}
