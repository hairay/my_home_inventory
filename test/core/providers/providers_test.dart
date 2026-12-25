import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/core/interfaces/notification_service.dart';
import 'package:my_home_inventory/core/interfaces/preferences_store.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/services/noop_notification_service.dart';
import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';
import 'package:my_home_inventory/features/items/data/drift_item_repository.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/search/data/drift_search_repository.dart';
import 'package:my_home_inventory/features/search/data/search_repository_providers.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';
import 'package:my_home_inventory/features/trash/data/drift_trash_repository.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';

import '../../helpers/fixed_clock.dart';
import '../../helpers/test_database.dart';

/// 與 repository 時間戳測試一致的固定時間。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

/// 載入被 [gate] 卡住的假偏好儲存，模擬緩慢載入；其餘操作直接轉發。
class DelayedStore implements PreferencesStore {
  DelayedStore(this._inner, this._gate);

  final PreferencesStore _inner;
  final Completer<void> _gate;

  @override
  Future<FieldVisibility> loadFieldVisibility() async {
    await _gate.future;
    return _inner.loadFieldVisibility();
  }

  @override
  Future<void> saveFieldVisibility(FieldVisibility v) {
    return _inner.saveFieldVisibility(v);
  }

  @override
  Future<ViewMode> loadViewMode() => _inner.loadViewMode();

  @override
  Future<void> saveViewMode(ViewMode v) => _inner.saveViewMode(v);

  @override
  Future<SortMode> loadSortMode() => _inner.loadSortMode();

  @override
  Future<void> saveSortMode(SortMode m) => _inner.saveSortMode(m);

  @override
  Future<ReminderSettings> loadReminderSettings() =>
      _inner.loadReminderSettings();

  @override
  Future<void> saveReminderSettings(ReminderSettings s) =>
      _inner.saveReminderSettings(s);
}

/// 載入正常、保存一律拋錯的假偏好儲存，驗證持久化失敗會向上傳播。
class FailingSaveStore implements PreferencesStore {
  @override
  Future<FieldVisibility> loadFieldVisibility() async =>
      FieldVisibility.fallback;

  @override
  Future<void> saveFieldVisibility(FieldVisibility v) async {
    throw StateError('模擬磁碟寫入失敗');
  }

  @override
  Future<ViewMode> loadViewMode() async => kDefaultViewMode;

  @override
  Future<void> saveViewMode(ViewMode v) async {
    throw StateError('模擬磁碟寫入失敗');
  }

  @override
  Future<SortMode> loadSortMode() async => kDefaultSortMode;

  @override
  Future<void> saveSortMode(SortMode m) async {
    throw StateError('模擬磁碟寫入失敗');
  }

  @override
  Future<ReminderSettings> loadReminderSettings() async =>
      ReminderSettings.fallback;

  @override
  Future<void> saveReminderSettings(ReminderSettings s) async {
    throw StateError('模擬磁碟寫入失敗');
  }
}

/// 建立以 mock 初始值餵入的 [SharedPreferencesStore]。
Future<SharedPreferencesStore> createStore(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return SharedPreferencesStore(prefs);
}

ProviderContainer createContainer({
  required AppDatabase db,
  PreferencesStore? store,
}) {
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(FixedClock(_t1)),
      preferencesStoreProvider.overrideWith(
        (Ref ref) async => store ?? await createStore(const <String, Object>{}),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('repository providers', () {
    test('以 in-memory DB 覆寫後建立各 repository，並實際作用於該 DB', () async {
      final AppDatabase db = createTestDatabase();
      final ProviderContainer container = createContainer(db: db);

      final nodeRepository = container.read(nodeRepositoryProvider);
      expect(nodeRepository, isA<DriftNodeRepository>());
      final itemRepository = container.read(itemRepositoryProvider);
      expect(itemRepository, isA<DriftItemRepository>());
      final trashRepository = container.read(trashRepositoryProvider);
      expect(trashRepository, isA<DriftTrashRepository>());
      final searchRepository = container.read(searchRepositoryProvider);
      expect(searchRepository, isA<DriftSearchRepository>());

      // Repository 必須實際讀寫被覆寫的 in-memory DB（而非未開啟的正式 DB）。
      final created = await nodeRepository.createSpace(
        '客廳',
        TemplateType.custom,
      );
      final Node? fetched = await nodeRepository.getNode(created.id);
      expect(fetched, isNotNull);
      expect(fetched!.name, equals('客廳'));
    });

    test('notificationServiceProvider 預設提供 Noop 實作', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      final NotificationService service = container.read(
        notificationServiceProvider,
      );
      expect(service, isA<NoopNotificationService>());
    });

    test('Noop 實作不拋例外且 requestPermission 回傳 true', () async {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      final NotificationService service = container.read(
        notificationServiceProvider,
      );
      await expectLater(service.requestPermission(), completion(isTrue));
      await service.showDailyDigest(
        const DigestSummary(
          expiredCount: 1,
          expiringCount: 2,
          lowStockCount: 3,
        ),
      );
      await service.scheduleDailyReminder(
        const ReminderSettings(),
        const DigestSummary(
          expiredCount: 0,
          expiringCount: 0,
          lowStockCount: 0,
        ),
      );
      await service.cancelAll();
    });
  });

  group('fieldVisibilityProvider', () {
    test('build() 由 preferencesStoreProvider 載入（預設全顯示）', () async {
      final AppDatabase db = createTestDatabase();
      final ProviderContainer container = createContainer(db: db);

      final FieldVisibility visibility = await container.read(
        fieldVisibilityProvider.future,
      );

      expect(visibility, equals(const FieldVisibility()));
    });

    test('build() 載入已保存的偏好值', () async {
      final AppDatabase db = createTestDatabase();
      const FieldVisibility saved = FieldVisibility(price: false, notes: false);
      final ProviderContainer container = createContainer(
        db: db,
        store: await createStore(<String, Object>{
          'settings.field_visibility': '{"price": false, "notes": false}',
        }),
      );

      final FieldVisibility visibility = await container.read(
        fieldVisibilityProvider.future,
      );

      expect(visibility, equals(saved));
    });

    test('set() 立即更新 state 並持久化', () async {
      final AppDatabase db = createTestDatabase();
      final SharedPreferencesStore store = await createStore(
        const <String, Object>{},
      );
      final ProviderContainer container = createContainer(db: db, store: store);

      // 先完成 build（載入預設值）。
      await container.read(fieldVisibilityProvider.future);
      expect(
        container.read(fieldVisibilityProvider).value!.visible(FieldKey.price),
        isTrue,
      );

      await container
          .read(fieldVisibilityProvider.notifier)
          .set(FieldKey.price, false);

      // state 立即更新。
      expect(
        container.read(fieldVisibilityProvider).value!.visible(FieldKey.price),
        isFalse,
      );
      // 且已寫入偏好儲存。
      final FieldVisibility persisted = await store.loadFieldVisibility();
      expect(persisted.visible(FieldKey.price), isFalse);
    });

    test('set() 連續更新保留其他欄位狀態', () async {
      final AppDatabase db = createTestDatabase();
      final ProviderContainer container = createContainer(
        db: db,
        store: await createStore(const <String, Object>{}),
      );

      await container.read(fieldVisibilityProvider.future);
      final notifier = container.read(fieldVisibilityProvider.notifier);
      await notifier.set(FieldKey.tags, false);
      await notifier.set(FieldKey.remindDaysBefore, false);

      final FieldVisibility current = container
          .read(fieldVisibilityProvider)
          .value!;
      expect(current.visible(FieldKey.tags), isFalse);
      expect(current.visible(FieldKey.remindDaysBefore), isFalse);
      expect(current.visible(FieldKey.price), isTrue);
    });
  });

  group('viewMode / sortMode / reminderSettings providers', () {
    test('viewModeProvider 載入預設並可 set() 更新', () async {
      final AppDatabase db = createTestDatabase();
      final ProviderContainer container = createContainer(
        db: db,
        store: await createStore(const <String, Object>{}),
      );

      expect(
        await container.read(viewModeProvider.future),
        equals(ViewMode.list),
      );
      await container.read(viewModeProvider.notifier).set(ViewMode.grid);
      expect(container.read(viewModeProvider).value, equals(ViewMode.grid));
    });

    test('sortModeProvider 載入預設並可 set() 更新', () async {
      final AppDatabase db = createTestDatabase();
      final ProviderContainer container = createContainer(
        db: db,
        store: await createStore(const <String, Object>{}),
      );

      expect(
        await container.read(sortModeProvider.future),
        equals(SortMode.name),
      );
      await container.read(sortModeProvider.notifier).set(SortMode.expiry);
      expect(container.read(sortModeProvider).value, equals(SortMode.expiry));
    });

    test('reminderSettingsProvider 載入預設並可 set() 更新', () async {
      final AppDatabase db = createTestDatabase();
      final ProviderContainer container = createContainer(
        db: db,
        store: await createStore(const <String, Object>{}),
      );

      expect(
        await container.read(reminderSettingsProvider.future),
        equals(const ReminderSettings()),
      );
      const ReminderSettings updated = ReminderSettings(
        enabled: false,
        hour: 22,
        minute: 15,
      );
      await container.read(reminderSettingsProvider.notifier).set(updated);
      expect(container.read(reminderSettingsProvider).value, equals(updated));
    });

    test('set() 後重新載入 store 仍取得更新後的值', () async {
      final AppDatabase db = createTestDatabase();
      final SharedPreferencesStore store = await createStore(
        const <String, Object>{},
      );
      final ProviderContainer container = createContainer(db: db, store: store);

      await container.read(reminderSettingsProvider.future);
      await container
          .read(reminderSettingsProvider.notifier)
          .set(const ReminderSettings(enabled: false, hour: 21, minute: 45));

      expect(
        await store.loadReminderSettings(),
        equals(const ReminderSettings(enabled: false, hour: 21, minute: 45)),
      );
    });
  });

  group('set() 的載入競態與錯誤傳播', () {
    test('載入中呼叫 set() 會等待載入完成，不以預設值覆寫既有偏好', () async {
      final Completer<void> gate = Completer<void>();
      final SharedPreferencesStore base = await createStore(<String, Object>{
        'settings.field_visibility': '{"notes": false}',
      });
      final ProviderContainer container = createContainer(
        db: createTestDatabase(),
        store: DelayedStore(base, gate),
      );

      // 載入被 gate 卡住時立即呼叫 set()。
      final Future<void> pendingSet = container
          .read(fieldVisibilityProvider.notifier)
          .set(FieldKey.price, false);
      expect(container.read(fieldVisibilityProvider).isLoading, isTrue);

      gate.complete();
      await pendingSet;

      // state 以「載入值 + 修改」為準，非預設值覆寫。
      final FieldVisibility current = container
          .read(fieldVisibilityProvider)
          .requireValue;
      expect(current.visible(FieldKey.notes), isFalse);
      expect(current.visible(FieldKey.price), isFalse);

      // 持久化內容同樣保留載入值。
      final FieldVisibility persisted = await base.loadFieldVisibility();
      expect(persisted.visible(FieldKey.notes), isFalse);
      expect(persisted.visible(FieldKey.price), isFalse);
    });

    test('持久化失敗時 set() 向上拋出例外，不靜默吞錯', () async {
      final ProviderContainer container = createContainer(
        db: createTestDatabase(),
        store: FailingSaveStore(),
      );

      // build() 載入正常（回預設值）。
      await container.read(fieldVisibilityProvider.future);

      await expectLater(
        container
            .read(fieldVisibilityProvider.notifier)
            .set(FieldKey.price, false),
        throwsStateError,
      );
    });
  });
}
