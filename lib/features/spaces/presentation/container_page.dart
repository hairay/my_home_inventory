import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/widgets/placeholder_page.dart';

/// 容器內容頁佔位：路由參數 [nodeId] 由 `/spaces/:nodeId` 傳入，
/// 顯示於說明文字以供驗證參數傳遞。
class ContainerPage extends StatelessWidget {
  const ContainerPage({super.key, required this.nodeId});

  /// 容器（或空間）的節點 id。
  final String nodeId;

  @override
  Widget build(BuildContext context) {
    return PlaceholderPage(
      title: '容器內容',
      message: 'nodeId: $nodeId\n將於 P2-2 實作',
    );
  }
}
