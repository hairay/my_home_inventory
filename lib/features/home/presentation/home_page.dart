import 'package:material_ui/material_ui.dart';

/// 首頁（今日動態）佔位頁；StatefulWidget 是為了讓 Widget Test 可驗證
/// 分頁切換後 State 身分不變（StatefulShellRoute.indexedStack 的保證）。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => HomePageState();
}

/// 暴露給測試驗證 State 身分用。
class HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('首頁')),
      body: const Center(child: Text('將於 P2-4 實作')),
    );
  }
}
