import 'package:material_ui/material_ui.dart';

/// 搜尋與篩選佔位頁（分頁）。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => SearchPageState();
}

/// 暴露給測試驗證 State 身分用。
class SearchPageState extends State<SearchPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('搜尋')),
      body: const Center(child: Text('將於 P2-5 實作')),
    );
  }
}
