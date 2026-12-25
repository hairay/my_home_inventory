import 'package:material_ui/material_ui.dart';

/// 設定與備份中心佔位頁（分頁）。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => SettingsPageState();
}

/// 暴露給測試驗證 State 身分用。
class SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: const Center(child: Text('將於 P2-6 實作')),
    );
  }
}
