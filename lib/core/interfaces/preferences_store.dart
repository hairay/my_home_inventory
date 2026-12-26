import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';

/// 使用者偏好儲存的抽象介面（Guardrails §2.6：平台能力一律經抽象介面
/// 注入，測試可替換為假實作）。
///
/// 實作必須保證：載入時遇到缺失、損壞或未知的值一律回退該設定的預設值，
/// 不得拋出例外。
abstract class PreferencesStore {
  Future<FieldVisibility> loadFieldVisibility();
  Future<void> saveFieldVisibility(FieldVisibility v);

  Future<ViewMode> loadViewMode();
  Future<void> saveViewMode(ViewMode v);

  Future<SortMode> loadSortMode();
  Future<void> saveSortMode(SortMode m);

  Future<ReminderSettings> loadReminderSettings();
  Future<void> saveReminderSettings(ReminderSettings s);

  Future<DateTime?> loadLastBackupAt();
  Future<void> saveLastBackupAt(DateTime? timestamp);
}
