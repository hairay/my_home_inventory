import 'package:my_home_inventory/core/interfaces/preferences_store.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';

/// 所有「載入」一律拋出 [StateError] 的假 [PreferencesStore]（供驗證偏好
/// 載入失敗時 UI 顯示失敗文案、不崩潰）；「保存」為 no-op。
final class ThrowingPreferencesStore implements PreferencesStore {
  ThrowingPreferencesStore({this.message = '測試用：偏好載入失敗'});

  final String message;

  Never _fail() => throw StateError(message);

  @override
  Never loadFieldVisibility() => _fail();

  @override
  Future<void> saveFieldVisibility(FieldVisibility v) async {}

  @override
  Never loadViewMode() => _fail();

  @override
  Future<void> saveViewMode(ViewMode v) async {}

  @override
  Never loadSortMode() => _fail();

  @override
  Future<void> saveSortMode(SortMode m) async {}

  @override
  Never loadReminderSettings() => _fail();

  @override
  Future<void> saveReminderSettings(ReminderSettings s) async {}

  @override
  Never loadLastBackupAt() => _fail();

  @override
  Future<void> saveLastBackupAt(DateTime? timestamp) async {}
}
