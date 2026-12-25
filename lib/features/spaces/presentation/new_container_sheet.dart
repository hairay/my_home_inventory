import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/application/node_actions_provider.dart';
import 'package:my_home_inventory/features/spaces/presentation/rename_node_dialog.dart';

/// 「新增容器」流程：名稱對話框（空白值由對話框擋下）→
/// `createContainer(parentId, name, TemplateType.custom)`。
///
/// 回傳是否建立成功；使用者取消命名時為 false。失敗時
/// nodeActionsProvider 轉為 AsyncError，錯誤 SnackBar 由容器內容頁的
/// `ref.listen` 呈現。
Future<bool> showNewContainerSheet(
  BuildContext context, {
  required String parentId,
}) async {
  final ProviderContainer container = ProviderScope.containerOf(
    context,
    listen: false,
  );
  final String? name = await showNodeNameDialog(
    context,
    title: '新增容器',
    initialName: '',
  );
  if (name == null || !context.mounted) {
    return false;
  }
  return container
      .read(nodeActionsProvider.notifier)
      .createContainer(parentId, name, TemplateType.custom);
}
