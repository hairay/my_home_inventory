import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/widgets/placeholder_page.dart';

/// 最近刪除（資源回收桶）佔位頁（`/settings/trash`）。
class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderPage(title: '最近刪除', message: '將於 P2-6 實作');
  }
}
