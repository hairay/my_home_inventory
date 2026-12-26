import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';

/// 欄位顯示偏好：`build()` 由 [preferencesStoreProvider] 載入，
/// [set] 立即更新 state 並持久化。
class FieldVisibilityNotifier extends AsyncNotifier<FieldVisibility> {
  @override
  Future<FieldVisibility> build() async {
    final store = await ref.watch(preferencesStoreProvider.future);
    return store.loadFieldVisibility();
  }

  /// 將 [key] 設為 [visible]：先等待 `build()` 完成（避免載入期間以
  /// 預設值覆寫既有偏好），再更新 state 並寫入偏好儲存；持久化失敗時
  /// 例外會向上拋出，不靜默吞錯。
  Future<void> set(FieldKey key, bool visible) async {
    await future;
    final FieldVisibility current = state.requireValue;
    final FieldVisibility updated = current.withField(key, visible);
    state = AsyncData(updated);
    final store = await ref.read(preferencesStoreProvider.future);
    await store.saveFieldVisibility(updated);
  }
}

final fieldVisibilityProvider =
    AsyncNotifierProvider<FieldVisibilityNotifier, FieldVisibility>(
      FieldVisibilityNotifier.new,
    );

/// 瀏覽模式偏好（網格／條列）。
class ViewModeNotifier extends AsyncNotifier<ViewMode> {
  @override
  Future<ViewMode> build() async {
    final store = await ref.watch(preferencesStoreProvider.future);
    return store.loadViewMode();
  }

  Future<void> set(ViewMode mode) async {
    await future;
    state = AsyncData(mode);
    final store = await ref.read(preferencesStoreProvider.future);
    await store.saveViewMode(mode);
  }
}

final viewModeProvider = AsyncNotifierProvider<ViewModeNotifier, ViewMode>(
  ViewModeNotifier.new,
);

/// 排序方式偏好。
class SortModeNotifier extends AsyncNotifier<SortMode> {
  @override
  Future<SortMode> build() async {
    final store = await ref.watch(preferencesStoreProvider.future);
    return store.loadSortMode();
  }

  Future<void> set(SortMode mode) async {
    await future;
    state = AsyncData(mode);
    final store = await ref.read(preferencesStoreProvider.future);
    await store.saveSortMode(mode);
  }
}

final sortModeProvider = AsyncNotifierProvider<SortModeNotifier, SortMode>(
  SortModeNotifier.new,
);

/// 每日彙整提醒設定偏好。
class ReminderSettingsNotifier extends AsyncNotifier<ReminderSettings> {
  @override
  Future<ReminderSettings> build() async {
    final store = await ref.watch(preferencesStoreProvider.future);
    return store.loadReminderSettings();
  }

  Future<void> set(ReminderSettings settings) async {
    await future;
    state = AsyncData(settings);
    final store = await ref.read(preferencesStoreProvider.future);
    await store.saveReminderSettings(settings);
  }
}

final reminderSettingsProvider =
    AsyncNotifierProvider<ReminderSettingsNotifier, ReminderSettings>(
      ReminderSettingsNotifier.new,
    );

/// 上次成功建立備份的 UTC 時間（供 30 天未備份提醒使用，PRD v1.3 US-10）。
class LastBackupAtNotifier extends AsyncNotifier<DateTime?> {
  @override
  Future<DateTime?> build() async {
    final store = await ref.watch(preferencesStoreProvider.future);
    return store.loadLastBackupAt();
  }

  Future<void> set(DateTime? timestamp) async {
    await future;
    final DateTime? utc = timestamp?.toUtc();
    state = AsyncData(utc);
    final store = await ref.read(preferencesStoreProvider.future);
    await store.saveLastBackupAt(utc);
  }
}

final lastBackupAtProvider =
    AsyncNotifierProvider<LastBackupAtNotifier, DateTime?>(
      LastBackupAtNotifier.new,
    );
