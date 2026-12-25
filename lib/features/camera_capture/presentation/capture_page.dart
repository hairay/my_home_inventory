import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/widgets/placeholder_page.dart';

/// 相機建檔頁佔位（中央浮動相機鍵 `/capture`）。
class CapturePage extends StatelessWidget {
  const CapturePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderPage(title: '相機建檔', message: '將於 Phase 3 實作');
  }
}
