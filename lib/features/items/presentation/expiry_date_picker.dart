import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/utils/iso_date.dart';

/// 批次表單共用：到期日 DatePicker（zh-TW，2020–2100）。
///
/// m8：初始日期由呼叫端傳入（取自 `clockProvider` 的「今天」；測試注入
/// FixedClock），不得使用 `DateTime.now()`；[selected] 為使用者已選日期
/// 時優先使用。
Future<DateTime?> pickExpiryDate(
  BuildContext context, {
  required DateTime now,
  DateTime? selected,
}) {
  return showDatePicker(
    context: context,
    initialDate: selected ?? now,
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
    helpText: '選擇到期日',
  );
}

/// 所選到期日在按鈕上的顯示文字（未選時為提示）。日期格式統一由
/// `core/utils` 的 [formatIsoDate] 輸出（nit：與批次列共用單一函式）。
String expiryButtonLabel(DateTime? selected) {
  if (selected == null) {
    return '選擇到期日（可選）';
  }
  return formatIsoDate(selected);
}
