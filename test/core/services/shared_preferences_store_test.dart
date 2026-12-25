import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_home_inventory/core/services/shared_preferences_store.dart';
import 'package:my_home_inventory/core/model/field_visibility.dart';
import 'package:my_home_inventory/core/model/reminder_settings.dart';
import 'package:my_home_inventory/core/model/sort_mode.dart';
import 'package:my_home_inventory/core/model/view_mode.dart';

Future<SharedPreferencesStore> storeWith(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return SharedPreferencesStore(prefs);
}

void main() {
  group('預設載入（未儲存任何值）', () {
    test('四組設定皆回傳預設值', () async {
      final SharedPreferencesStore store = await storeWith(
        const <String, Object>{},
      );

      expect(
        await store.loadFieldVisibility(),
        equals(const FieldVisibility()),
      );
      expect(await store.loadViewMode(), equals(ViewMode.list));
      expect(await store.loadSortMode(), equals(SortMode.name));
      expect(
        await store.loadReminderSettings(),
        equals(const ReminderSettings()),
      );
    });
  });

  group('保存與載入往返', () {
    test('欄位顯示偏好往返一致', () async {
      final SharedPreferencesStore store = await storeWith(
        const <String, Object>{},
      );
      const FieldVisibility original = FieldVisibility(
        price: false,
        notes: false,
        tags: false,
        minQuantity: false,
      );

      await store.saveFieldVisibility(original);

      expect(await store.loadFieldVisibility(), equals(original));
    });

    test('瀏覽模式往返一致', () async {
      final SharedPreferencesStore store = await storeWith(
        const <String, Object>{},
      );

      await store.saveViewMode(ViewMode.grid);

      expect(await store.loadViewMode(), equals(ViewMode.grid));
    });

    test('排序方式往返一致', () async {
      final SharedPreferencesStore store = await storeWith(
        const <String, Object>{},
      );

      await store.saveSortMode(SortMode.expiry);

      expect(await store.loadSortMode(), equals(SortMode.expiry));
    });

    test('提醒設定往返一致', () async {
      final SharedPreferencesStore store = await storeWith(
        const <String, Object>{},
      );
      const ReminderSettings original = ReminderSettings(
        enabled: false,
        hour: 21,
        minute: 30,
      );

      await store.saveReminderSettings(original);

      expect(await store.loadReminderSettings(), equals(original));
    });

    test('重複保存以最後一次為準', () async {
      final SharedPreferencesStore store = await storeWith(
        const <String, Object>{},
      );

      await store.saveViewMode(ViewMode.grid);
      await store.saveViewMode(ViewMode.list);

      expect(await store.loadViewMode(), equals(ViewMode.list));
    });
  });

  group('損壞或未知值回退預設', () {
    test('欄位顯示偏好 JSON 損壞時回退預設', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        'settings.field_visibility': 'not-json{',
      });

      expect(
        await store.loadFieldVisibility(),
        equals(const FieldVisibility()),
      );
    });

    test('欄位顯示偏好 JSON 不是物件時回退預設', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        'settings.field_visibility': '[1, 2]',
      });

      expect(
        await store.loadFieldVisibility(),
        equals(const FieldVisibility()),
      );
    });

    test('欄位顯示偏好部分值型別錯誤時僅該欄位回退預設', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        // price 存成非 bool；其餘欄位缺省。
        'settings.field_visibility': '{"price": 3}',
      });

      final FieldVisibility loaded = await store.loadFieldVisibility();
      expect(loaded.price, isTrue);
      expect(loaded.notes, isTrue);
    });

    test('瀏覽模式未知字串回退預設（list）', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        'settings.view_mode': 'table',
      });

      expect(await store.loadViewMode(), equals(ViewMode.list));
    });

    test('排序方式未知字串回退預設（name）', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        'settings.sort_mode': 'random',
      });

      expect(await store.loadSortMode(), equals(SortMode.name));
    });

    test('提醒時間超出範圍回退預設時間，合法值保留', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        'settings.reminder.enabled': false,
        'settings.reminder.hour': 24,
        'settings.reminder.minute': 99,
      });

      final ReminderSettings loaded = await store.loadReminderSettings();
      expect(loaded.enabled, isFalse);
      expect(loaded.hour, equals(8));
      expect(loaded.minute, equals(0));
    });

    test('提醒時間型別錯誤回退預設', () async {
      final SharedPreferencesStore store = await storeWith(<String, Object>{
        'settings.reminder.enabled': 'yes',
        'settings.reminder.hour': 'eight',
        'settings.reminder.minute': 'zero',
      });

      expect(
        await store.loadReminderSettings(),
        equals(const ReminderSettings()),
      );
    });
  });
}
