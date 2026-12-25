import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/widgets/placeholder_page.dart';

/// 物品詳情與編輯頁佔位：路由參數 [itemId] 由 `/items/:itemId` 傳入，
/// 顯示於說明文字以供驗證參數傳遞。
class ItemDetailPage extends StatelessWidget {
  const ItemDetailPage({super.key, required this.itemId});

  /// 物品 id。
  final String itemId;

  @override
  Widget build(BuildContext context) {
    return PlaceholderPage(
      title: '物品詳情',
      message: 'itemId: $itemId\n將於 P2-3 實作',
    );
  }
}
