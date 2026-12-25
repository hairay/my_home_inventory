import 'package:material_ui/material_ui.dart';

/// P2-0 各頁面的共同佔位框架：Scaffold + AppBar 標題 + 一行說明文字。
///
/// 僅用於 App 骨架切片；各頁面的真正內容於對應 Phase 2 切片中實作。
class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage({
    super.key,
    required this.title,
    this.message = '將於 P2-x 實作',
  });

  /// AppBar 標題。
  final String title;

  /// 頁面中的一行說明（預設「將於 P2-x 實作」）。
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(child: Text(message, textAlign: TextAlign.center)),
    );
  }
}
