import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/utils/quantity_format.dart';
import 'package:my_home_inventory/features/home/application/home_actions_provider.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/items/presentation/expiry_badge.dart';
import 'package:my_home_inventory/features/items/presentation/quantity_undo_snack_bar.dart';

/// 首頁待辦的單一到期卡片（US-03，批次層級）：
///
/// * 內容：物品名稱、效期徽章（`ExpiryBadge`）、數量與位置麵包屑；
///   點擊卡片導向物品詳情 `/items/<itemId>`。
/// * 左滑（endToStart）＝「用完」（危險色）：`consumeLotAll` 僅扣**該
///   批次**（TC-LOT-01），5 秒 Undo（note `undo` 的 `ADJUST` 還原）。
/// * 右滑（startToEnd）＝「明天再提醒」（次要色）：`snooze_until` 設為
///   明天，5 秒 Undo（`clearSnooze` 清除延後）。
///
/// 動作會讓卡片從清單消失（數量歸 0／延後後被查詢排除），因此
/// messenger 與 ProviderContainer 於 **await 之前**取得，Undo SnackBar
/// 在卡片卸載後仍能顯示。
final class DueLotTile extends ConsumerWidget {
  const DueLotTile({super.key, required this.card, required this.now});

  /// 卡片資料（候選＋歸類結果）。
  final DueLotCard card;

  /// 「今天」（注入以便與領域邏輯一致）。
  final DateTime now;

  /// 左滑「用完」。
  ///
  /// messenger／container 於 await 前取得：動作完成後卡片會從清單
  /// 消失（widget 卸載），屆時不能再從 context 查找。
  Future<void> _consume(BuildContext context) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final QuantityChange? change = await container
        .read(homeActionsProvider.notifier)
        .consumeLotAll(card.candidate.lot.id);
    if (change != null) {
      // Undo 經 QuickQuantityNotifier（同批次列的「用完」）：note `undo`
      // 的 ADJUST 紀錄還原數量。
      showQuantityChangeSnackBarOn(
        messenger,
        container,
        change: change,
        message: '批次已用完',
      );
    }
    // 失敗：homeActionsProvider 的 AsyncError 由首頁 ref.listen 呈現
    // SnackBar，此處不重複顯示。
  }

  /// 右滑「明天再提醒」。
  Future<void> _snooze(BuildContext context) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final bool snoozed = await container
        .read(homeActionsProvider.notifier)
        .snoozeTomorrow(card.candidate.lot.id);
    if (snoozed) {
      messenger.showSnackBar(
        SnackBar(
          key: const Key('snooze_undo_snackbar'),
          duration: kUndoSnackBarDuration,
          content: const Text('已延後至明天'),
          action: SnackBarAction(
            key: const Key('snooze_undo_action'),
            label: '復原',
            onPressed: () async {
              final bool undone = await container
                  .read(homeActionsProvider.notifier)
                  .undoSnooze(card.candidate.lot.id);
              if (!undone) {
                messenger.showSnackBar(
                  const SnackBar(
                    key: Key('snooze_undo_failed_snackbar'),
                    duration: kUndoSnackBarDuration,
                    content: Text('還原失敗，批次可能已不存在'),
                  ),
                );
              }
            },
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DueLotCandidate candidate = card.candidate;
    final String lotId = candidate.lot.id;
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Slidable(
      key: Key('due_card_$lotId'),
      // 同組標記：配對首頁的 SlidableAutoCloseBehavior——同時僅允許
      // 一張卡片展開；捲動收合由 Slidable.closeOnScroll（預設 true）。
      groupTag: 'home_due_cards',
      // 左滑（從尾端往起點拖）→「用完」。
      endActionPane: ActionPane(
        motion: const BehindMotion(),
        extentRatio: 0.35,
        children: <Widget>[
          SlidableAction(
            key: Key('due_card_consume_$lotId'),
            onPressed: (BuildContext actionContext) => _consume(actionContext),
            backgroundColor: colors.error,
            foregroundColor: colors.onError,
            icon: Icons.check_circle_outline,
            label: '用完',
          ),
        ],
      ),
      // 右滑（從起點往尾端拖）→「明天再提醒」。
      startActionPane: ActionPane(
        motion: const BehindMotion(),
        extentRatio: 0.45,
        children: <Widget>[
          SlidableAction(
            key: Key('due_card_snooze_$lotId'),
            onPressed: (BuildContext actionContext) => _snooze(actionContext),
            backgroundColor: colors.secondaryContainer,
            foregroundColor: colors.onSecondaryContainer,
            icon: Icons.notifications_paused_outlined,
            label: '明天再提醒',
          ),
        ],
      ),
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          key: Key('due_card_tap_$lotId'),
          onTap: () => context.push('/items/${candidate.item.id}'),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        candidate.item.name,
                        key: Key('due_card_name_$lotId'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ExpiryBadge(
                      status: switch (card.kind) {
                        DueKind.expired => ExpiryStatus.expired,
                        DueKind.expiringSoon => ExpiryStatus.expiringSoon,
                      },
                      now: now,
                      expiryDate: candidate.expiryDate,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '數量 ${formatQuantity(candidate.lot.quantity)}'
                  ' ${candidate.item.unit ?? '件'}',
                  key: Key('due_card_quantity_$lotId'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
                if (candidate.locationPath?.isNotEmpty ?? false) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    candidate.locationPath!,
                    key: Key('due_card_location_$lotId'),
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
      ),
    );
  }
}
