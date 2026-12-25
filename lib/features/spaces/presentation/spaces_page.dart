import 'package:material_ui/material_ui.dart';

/// 空間與容器總覽佔位頁（分頁）。
class SpacesPage extends StatefulWidget {
  const SpacesPage({super.key});

  @override
  State<SpacesPage> createState() => SpacesPageState();
}

/// 暴露給測試驗證 State 身分用。
class SpacesPageState extends State<SpacesPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('空間')),
      body: const Center(child: Text('將於 P2-1 實作')),
    );
  }
}
