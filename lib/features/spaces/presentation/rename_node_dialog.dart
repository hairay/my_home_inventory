import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/widgets/name_dialog.dart';

/// 改名流程（語意包裝；行為與 [showNodeNameDialog] 相同）。對話框本身
/// 為 core 的共用元件，空間與標籤管理頁共用。
Future<String?> showRenameNodeDialog(
  BuildContext context, {
  required String initialName,
}) {
  return showNodeNameDialog(context, title: '改名', initialName: initialName);
}
