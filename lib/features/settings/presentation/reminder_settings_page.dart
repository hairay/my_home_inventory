import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/widgets/placeholder_page.dart';

/// 到期提醒規則設定佔位頁（`/settings/reminders`）。
class ReminderSettingsPage extends StatelessWidget {
  const ReminderSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const PlaceholderPage(title: '到期提醒', message: '將於 P2-7 實作');
  }
}
