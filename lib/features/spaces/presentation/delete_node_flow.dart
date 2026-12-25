import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/presentation/node_picker_sheet.dart';

/// 刪除確認的分流決定。
enum _DeleteDecision {
  /// 純確認（子樹無物品）：直接 deleteSubtree。
  delete,

  /// 有物品：「內容一併移至最近刪除」→ deleteSubtree。
  keepInTrash,

  /// 有物品：「先搬到其他位置」→ moveItemsAway → deleteSubtree。
  moveAway,
}

/// 刪除節點前的確認與分流（DATABASE_DESIGN.md §4.2）。
///
/// * 子樹無物品 → 單純確認對話框（說明包含容器數）→ `deleteSubtree`。
/// * 子樹有物品 → 兩個選項：「內容一併移至最近刪除」（`deleteSubtree`）；
///   「先搬到其他位置」→ `showNodePickerSheet` 選目標 → `moveItemsAway`
///   → 成功後 `deleteSubtree`（picker 取消則整個流程取消、不刪除）。
/// * 對話框說明「可於 30 天內從最近刪除還原」。
///
/// 回傳是否已執行刪除（true = 子樹已移至最近刪除）。
Future<bool> confirmDeleteNode(
  BuildContext context, {
  required NodeActionsNotifier actions,
  required Node node,
  required int itemCount,
  required int containerCount,
}) async {
  final _DeleteDecision? decision = await showDialog<_DeleteDecision>(
    context: context,
    builder: (BuildContext dialogContext) => _DeleteNodeDialog(
      node: node,
      itemCount: itemCount,
      containerCount: containerCount,
    ),
  );
  switch (decision) {
    case _DeleteDecision.delete:
    case _DeleteDecision.keepInTrash:
      return actions.deleteSubtree(node.id);
    case _DeleteDecision.moveAway:
      if (!context.mounted) {
        return false;
      }
      final Node? target = await showNodePickerSheet(
        context,
        excludingSubtreeOf: node.id,
        title: '選擇要搬入的位置',
      );
      if (target == null) {
        // 使用者在 picker 取消 → 整個流程取消，不搬移也不刪除。
        return false;
      }
      final bool moved = await actions.moveItemsAway(
        fromNodeId: node.id,
        toNodeId: target.id,
      );
      if (!moved) {
        return false;
      }
      return actions.deleteSubtree(node.id);
    case null:
      return false;
  }
}

/// 刪除確認說明文字（一律含 30 天還原說明）。
String _deleteMessage(Node node, int itemCount, int containerCount) {
  const String restore = '可於 $kSoftDeleteRetentionDays 天內從最近刪除還原';
  if (itemCount > 0) {
    return '「${node.name}」子樹內有 $itemCount 件物品。'
        '「內容一併移至最近刪除」會連同物品一起刪除；'
        '「先搬到其他位置」會先把物品搬走再刪除容器。$restore。';
  }
  if (containerCount > 0) {
    return '將刪除「${node.name}」與其下 $containerCount 個容器。$restore。';
  }
  return '將刪除「${node.name}」。$restore。';
}

final class _DeleteNodeDialog extends StatelessWidget {
  const _DeleteNodeDialog({
    required this.node,
    required this.itemCount,
    required this.containerCount,
  });

  final Node node;
  final int itemCount;
  final int containerCount;

  @override
  Widget build(BuildContext context) {
    final bool hasItems = itemCount > 0;
    final ColorScheme colors = Theme.of(context).colorScheme;
    final ButtonStyle dangerStyle = FilledButton.styleFrom(
      backgroundColor: colors.error,
      foregroundColor: colors.onError,
    );
    return AlertDialog(
      key: const Key('delete_node_dialog'),
      title: Text('刪除「${node.name}」？'),
      content: Text(_deleteMessage(node, itemCount, containerCount)),
      actions: <Widget>[
        // 破壞性確認對話框：預設焦點落在「取消」，Enter 不會誤觸刪除。
        TextButton(
          key: const Key('delete_cancel'),
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        if (hasItems) ...<Widget>[
          TextButton(
            key: const Key('delete_with_items'),
            onPressed: () =>
                Navigator.of(context).pop(_DeleteDecision.keepInTrash),
            style: TextButton.styleFrom(foregroundColor: colors.error),
            child: const Text('內容一併移至最近刪除'),
          ),
          FilledButton(
            key: const Key('delete_move_items_away'),
            onPressed: () =>
                Navigator.of(context).pop(_DeleteDecision.moveAway),
            child: const Text('先搬到其他位置'),
          ),
        ] else
          FilledButton(
            key: const Key('delete_confirm'),
            style: dangerStyle,
            onPressed: () => Navigator.of(context).pop(_DeleteDecision.delete),
            child: const Text('刪除'),
          ),
      ],
    );
  }
}
