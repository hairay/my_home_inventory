import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/features/items/application/quick_quantity_provider.dart';
import 'package:my_home_inventory/features/items/domain/item_summary.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/items/presentation/item_tile.dart';
import 'package:my_home_inventory/features/items/presentation/lot_list.dart';
import 'package:my_home_inventory/features/items/presentation/quantity_undo_snack_bar.dart';

/// 條列視圖（PRD §3.3）：每列可展開顯示批次清單（[LotList]），尾端為
/// 快速 −／＋（FEFO）。物品名稱獨立可點、直接導向 `/items/<id>`（展開
/// 手勢作用於列的其餘區域）。
final class ItemListView extends StatelessWidget {
  const ItemListView({super.key, required this.summaries, required this.now});

  /// 已排序的物品彙整。
  final List<ItemSummary> summaries;

  /// 「今天」（注入以便測試與領域邏輯一致）。
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('item_list_view'),
      children: <Widget>[
        for (final ItemSummary summary in summaries)
          _ItemListRow(summary: summary, now: now),
      ],
    );
  }
}

/// 條列單行：ExpansionTile 展開批次清單；trailing 為快速 −／＋。
final class _ItemListRow extends ConsumerWidget {
  const _ItemListRow({required this.summary, required this.now});

  final ItemSummary summary;
  final DateTime now;

  /// 快速 −／＋（FEFO）。回傳 null 表示動作失敗：無批次情境顯示
  /// 「尚無批次」＋「新增批次」動作（**不自動建立批次**），其他失敗
  /// 顯示通用訊息；兩者皆取代容器內容頁對 quickQuantityProvider 的
  /// 錯誤監聽（該處才有 itemId，避免雙 SnackBar）。
  Future<void> _quickChange(
    BuildContext context,
    WidgetRef ref, {
    required bool consume,
  }) async {
    final QuickQuantityNotifier notifier = ref.read(
      quickQuantityProvider.notifier,
    );
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final ProviderContainer container = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final QuantityChange? change = consume
        ? await notifier.consumeOne(summary.item.id)
        : await notifier.restockOne(summary.item.id);
    if (change != null) {
      if (context.mounted) {
        showQuantityChangeSnackBar(
          context,
          change: change,
          message: consume ? '已扣減 1 件' : '已新增 1 件',
        );
      }
      return;
    }
    final Object? error = container.read(quickQuantityProvider).error;
    if (error is NoLotAvailableException) {
      // m2：物品沒有任何可用批次 → 引導「新增批次」（不自動建立批次）。
      if (context.mounted) {
        showNoLotSnackBar(context, itemId: summary.item.id);
      }
      return;
    }
    if (error is InvalidQuantityException) {
      // m2：批次存在但數量不足（如 0.5 < 1）→ 與無批次分流訊息。
      messenger.showSnackBar(
        const SnackBar(
          duration: kUndoSnackBarDuration,
          content: Text('批次剩餘數量不足'),
        ),
      );
      return;
    }
    messenger.showSnackBar(const SnackBar(content: Text('操作失敗，請再試一次')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // m4 並發防護：動作進行中（loading）一律 disable 快速 −／＋，
    // 不可能在上一個動作完成前再次觸發（規格：動作不可並發）。
    final bool busy = ref.watch(quickQuantityProvider) is AsyncLoading;
    return ExpansionTile(
      key: Key('item_row_${summary.item.id}'),
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      title: ItemTile(
        summary: summary,
        now: now,
        variant: ItemTileVariant.list,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          IconButton(
            key: Key('quick_minus_${summary.item.id}'),
            tooltip: '快速扣 1 件（最早到期優先）',
            onPressed: busy
                ? null
                : () => _quickChange(context, ref, consume: true),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          IconButton(
            key: Key('quick_plus_${summary.item.id}'),
            tooltip: '快速加 1 件（最晚到期或無到期日優先）',
            onPressed: busy
                ? null
                : () => _quickChange(context, ref, consume: false),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: LotList(
            itemId: summary.item.id,
            unit: summary.item.unit,
            now: now,
            remindDaysBefore: summary.item.remindDaysBefore,
          ),
        ),
      ],
    );
  }
}
