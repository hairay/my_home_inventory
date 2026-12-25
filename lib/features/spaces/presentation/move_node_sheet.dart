import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/presentation/node_picker_sheet.dart';

/// 通用搬移流程：picker 選目標 → `moveNode`（P2-1 定義，容器內容頁
/// P2-2 重用；防循環與空間限制由 repository 檢查）。
///
/// 回傳是否搬移成功；使用者在 picker 取消或動作失敗時為 false。
Future<bool> showMoveNodeSheet(BuildContext context, String nodeId) async {
  final Node? target = await showNodePickerSheet(
    context,
    excludingSubtreeOf: nodeId,
    title: '搬移到',
  );
  if (target == null) {
    return false;
  }
  if (!context.mounted) {
    return false;
  }
  final ProviderContainer container = ProviderScope.containerOf(
    context,
    listen: false,
  );
  return container
      .read(nodeActionsProvider.notifier)
      .moveNode(nodeId, target.id);
}
