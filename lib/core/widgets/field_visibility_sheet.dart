import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/widgets/field_visibility_list.dart';

/// 可重用的「欄位顯示」切換 sheet（物品詳情頁與設定頁共用；位於 core，
/// feature 之間不互相 import presentation）。
///
/// 列出全部 10 個 [FieldKey] 的 Switch，切換即時呼叫
/// `fieldVisibilityProvider.notifier.set`（立即更新 state 並持久化）。
/// 隱藏欄位不刪除已存值（PRD §4、TC-UI-01）——本 sheet 只改顯示偏好。
Future<void> showFieldVisibilitySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => const FieldVisibilitySheet(),
  );
}

/// 欄位顯示偏好 sheet（無狀態：切換直接寫入 provider）。
///
/// 清單本身為共用的 [FieldVisibilityList]；本 sheet 只負責標題列、關閉
/// 鈕與版面（API 與 Key 不變）。
final class FieldVisibilitySheet extends ConsumerWidget {
  const FieldVisibilitySheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Column(
        key: const Key('field_visibility_sheet'),
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '欄位顯示',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const Key('field_visibility_close'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                  tooltip: '關閉',
                ),
              ],
            ),
          ),
          const Flexible(child: FieldVisibilityList()),
        ],
      ),
    );
  }
}
