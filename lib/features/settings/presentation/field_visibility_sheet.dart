import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';

/// 可重用的「欄位顯示」切換 sheet（P2-3 物品詳情頁與 P2-6 設定頁共用）。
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

/// [FieldKey] → 使用者可讀標籤（物品詳情頁／編輯表單沿用同一組名稱）。
String fieldKeyLabel(FieldKey key) {
  return switch (key) {
    FieldKey.warrantyDate => '保固期',
    FieldKey.price => '價格',
    FieldKey.purchaseDate => '購買日期',
    FieldKey.url => '網址',
    FieldKey.loanedTo => '借出對象',
    FieldKey.notes => '備註',
    FieldKey.barcode => '條碼',
    FieldKey.minQuantity => '低庫存門檻',
    FieldKey.remindDaysBefore => '提醒天數',
    FieldKey.tags => '標籤',
  };
}

/// 欄位顯示偏好 sheet（無狀態：切換直接寫入 provider）。
final class FieldVisibilitySheet extends ConsumerWidget {
  const FieldVisibilitySheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<FieldVisibility> visibilityAsync = ref.watch(
      fieldVisibilityProvider,
    );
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
          Flexible(
            child: visibilityAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(),
              ),
              error: (Object error, StackTrace stackTrace) => Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '載入偏好失敗，請關閉後再試',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              data: (FieldVisibility visibility) => ListView(
                shrinkWrap: true,
                children: <Widget>[
                  for (final FieldKey key in FieldKey.values)
                    SwitchListTile(
                      key: Key('field_visibility_switch_${key.name}'),
                      title: Text(fieldKeyLabel(key)),
                      value: visibility.visible(key),
                      onChanged: (bool value) async {
                        // set 先等待偏好載入完成再更新 state 並持久化；
                        // 持久化失敗的例外向上拋出，不靜默吞錯。
                        await ref
                            .read(fieldVisibilityProvider.notifier)
                            .set(key, value);
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
