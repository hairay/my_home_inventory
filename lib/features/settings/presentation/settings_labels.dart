import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/utils/date_time_format.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart';

/// 設定頁各列摘要文字的產生器（純函式，便於單元測試）。

/// 「提醒設定」列的摘要：開啟時附每日提醒時間。
String reminderSummaryLabel(ReminderSettings settings) {
  return settings.enabled ? '開啟 · 每日 ${settings.timeLabel}' : '已關閉';
}

/// 提醒設定頁「下次提醒」列的顯示：`YYYY/MM/DD HH:mm`；已關閉（null）
/// 顯示「已關閉」。
String reminderNextFireLabel(DateTime? nextFireTime) {
  final DateTime? fire = nextFireTime;
  if (fire == null) {
    return '已關閉';
  }
  return formatCalendarDateTime(fire);
}

/// 「欄位顯示」列的摘要：已關閉的欄位數。
String fieldVisibilitySummaryLabel(FieldVisibility visibility) {
  final int hiddenCount = FieldKey.values
      .where((FieldKey key) => !visibility.visible(key))
      .length;
  return hiddenCount == 0 ? '全部欄位皆顯示' : '已關閉 $hiddenCount 個欄位';
}

/// 「標籤管理」列的摘要：作用中標籤數。
String tagCountLabel(int count) => '$count 個標籤';

/// 「最近刪除」列的摘要：作用中批次數。
String batchCountLabel(int count) => count == 0 ? '最近刪除是空的' : '$count 個批次';

/// 清理數量的共用片段：`N 件物品、M 個容器、K 個檔案`。
String _maintenanceCountsLabel(MaintenanceSummary summary) {
  return '${summary.purge.purgedItems} 件物品、'
      '${summary.purge.purgedNodes} 個容器、'
      '${summary.deletedFiles.length} 個檔案';
}

/// 「資料清理」列的最近一次結果摘要：來源（自動／手動）、時間與數量；
/// 有檔案清理失敗時附失敗數。
String maintenanceSummaryLabel(MaintenanceSummary summary) {
  final String trigger = summary.trigger == MaintenanceTrigger.startup
      ? '自動'
      : '手動';
  final StringBuffer label = StringBuffer()
    ..write('最近一次（$trigger）：')
    ..write(formatDateTimeMinute(summary.ranAt))
    ..write(' · 清除 ')
    ..write(_maintenanceCountsLabel(summary));
  if (summary.failed.isNotEmpty) {
    label.write('（${summary.failed.length} 個檔案清理失敗）');
  }
  return label.toString();
}

/// 手動清理成功後的 SnackBar 文案。
String maintenanceResultLabel(MaintenanceSummary summary) {
  final StringBuffer label = StringBuffer()
    ..write('已清除 ')
    ..write(_maintenanceCountsLabel(summary));
  if (summary.failed.isNotEmpty) {
    label.write('；${summary.failed.length} 個檔案清理失敗');
  }
  return label.toString();
}
