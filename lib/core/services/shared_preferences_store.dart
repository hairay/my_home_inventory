import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/interfaces/preferences_store.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';

/// 以 shared_preferences（legacy `SharedPreferences` API）實作的
/// [PreferencesStore]。
///
/// `SharedPreferences` 採私有建構子，統一經 `SharedPreferences.getInstance()`
/// 取得實例；測試以 `SharedPreferences.setMockInitialValues(...)` 提供初始值
/// （見 `test/helpers/pump_app.dart`）。
///
/// 載入遇到損壞或未知值時一律回退預設，不拋例外。
class SharedPreferencesStore implements PreferencesStore {
  SharedPreferencesStore(this._prefs);

  final SharedPreferences _prefs;

  static const String _kFieldVisibility = 'settings.field_visibility';
  static const String _kViewMode = 'settings.view_mode';
  static const String _kSortMode = 'settings.sort_mode';
  static const String _kReminderEnabled = 'settings.reminder.enabled';
  static const String _kReminderHour = 'settings.reminder.hour';
  static const String _kReminderMinute = 'settings.reminder.minute';
  static const String _kLastBackupAtMs = 'settings.backup.last_at_ms';

  @override
  Future<FieldVisibility> loadFieldVisibility() async {
    final String? raw = _stringOrNull(_kFieldVisibility);
    if (raw == null) {
      return FieldVisibility.fallback;
    }
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return FieldVisibility.fromJson(decoded);
      }
    } on FormatException {
      // 損壞的 JSON 依規格回退預設值，不視為錯誤往上拋。
    }
    return FieldVisibility.fallback;
  }

  @override
  Future<void> saveFieldVisibility(FieldVisibility v) {
    return _prefs.setString(_kFieldVisibility, jsonEncode(v.toJson()));
  }

  @override
  Future<ViewMode> loadViewMode() async {
    return tryParseViewMode(_stringOrNull(_kViewMode)) ?? kDefaultViewMode;
  }

  @override
  Future<void> saveViewMode(ViewMode v) {
    return _prefs.setString(_kViewMode, v.name);
  }

  @override
  Future<SortMode> loadSortMode() async {
    return tryParseSortMode(_stringOrNull(_kSortMode)) ?? kDefaultSortMode;
  }

  @override
  Future<void> saveSortMode(SortMode m) {
    return _prefs.setString(_kSortMode, m.name);
  }

  @override
  Future<ReminderSettings> loadReminderSettings() async {
    final bool enabled =
        _boolOrNull(_kReminderEnabled) ?? ReminderSettings.fallback.enabled;
    final int hour =
        _intOrNull(_kReminderHour) ?? ReminderSettings.fallback.hour;
    final int minute =
        _intOrNull(_kReminderMinute) ?? ReminderSettings.fallback.minute;
    return ReminderSettings(
      enabled: enabled,
      // 儲存值超出合法範圍時回退預設時間。
      hour: hour >= 0 && hour <= 23 ? hour : ReminderSettings.fallback.hour,
      minute: minute >= 0 && minute <= 59
          ? minute
          : ReminderSettings.fallback.minute,
    );
  }

  @override
  Future<void> saveReminderSettings(ReminderSettings s) async {
    await _prefs.setBool(_kReminderEnabled, s.enabled);
    await _prefs.setInt(_kReminderHour, s.hour);
    await _prefs.setInt(_kReminderMinute, s.minute);
  }

  @override
  Future<DateTime?> loadLastBackupAt() async {
    final int? epochMs = _intOrNull(_kLastBackupAtMs);
    if (epochMs == null || epochMs < 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
  }

  @override
  Future<void> saveLastBackupAt(DateTime? timestamp) async {
    if (timestamp == null) {
      await _prefs.remove(_kLastBackupAtMs);
      return;
    }
    await _prefs.setInt(
      _kLastBackupAtMs,
      timestamp.toUtc().millisecondsSinceEpoch,
    );
  }

  /// 讀取字串值；儲存值型別不符時回傳 null（`getString` 對錯型值會拋
  /// TypeError，規格要求一律回退預設、不拋例外）。
  String? _stringOrNull(String key) {
    final Object? value = _prefs.get(key);
    return value is String ? value : null;
  }

  /// 讀取 bool 值；儲存值型別不符時回傳 null。
  bool? _boolOrNull(String key) {
    final Object? value = _prefs.get(key);
    return value is bool ? value : null;
  }

  /// 讀取 int 值；儲存值型別不符時回傳 null。
  int? _intOrNull(String key) {
    final Object? value = _prefs.get(key);
    return value is int ? value : null;
  }
}
