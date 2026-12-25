import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/widgets/field_visibility_list.dart';

/// 欄位顯示偏好設定頁（`/settings/fields`）：內嵌與物品詳情頁 sheet 同源
/// 的 [FieldVisibilityList]（同一個 `fieldVisibilityProvider`，TC-UI-01）。
///
/// 關閉欄位只隱藏顯示，不刪除已儲存的值；重新開啟即以原值顯示。
final class FieldVisibilityPage extends StatelessWidget {
  const FieldVisibilityPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const Key('field_visibility_page'),
      appBar: AppBar(title: const Text('欄位顯示')),
      body: ListView(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              '關閉的欄位不會顯示在物品詳情與編輯表單；已儲存的值會保留，'
              '重新開啟即恢復顯示。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          const FieldVisibilityList(),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
