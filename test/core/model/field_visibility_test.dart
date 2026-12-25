import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/model/field_visibility.dart';

void main() {
  group('FieldVisibility 預設值', () {
    test('預設全部欄位顯示', () {
      const FieldVisibility visibility = FieldVisibility();

      for (final FieldKey key in FieldKey.values) {
        expect(visibility.visible(key), isTrue, reason: '${key.name} 應預設顯示');
      }
      expect(visibility, equals(FieldVisibility.allVisible()));
      expect(visibility, equals(FieldVisibility.fallback));
    });
  });

  group('copyWith', () {
    test('只改動指定欄位，其餘欄位與原物件不變', () {
      const FieldVisibility base = FieldVisibility();

      final FieldVisibility updated = base.copyWith(price: false, tags: false);

      expect(updated.price, isFalse);
      expect(updated.tags, isFalse);
      expect(updated.warrantyDate, isTrue);
      expect(updated.notes, isTrue);
      expect(updated.minQuantity, isTrue);
      // 原物件不受影響（immutable）。
      expect(base.price, isTrue);
      expect(base.tags, isTrue);
      expect(updated, isNot(equals(base)));
    });

    test('visible()/withField() 依 key 更新對應欄位', () {
      FieldVisibility visibility = const FieldVisibility();

      visibility = visibility.withField(FieldKey.notes, false);
      visibility = visibility.withField(FieldKey.url, false);
      visibility = visibility.withField(FieldKey.notes, true);

      expect(visibility.visible(FieldKey.notes), isTrue);
      expect(visibility.visible(FieldKey.url), isFalse);
    });

    test('== 與 hashCode 對相等物件一致', () {
      const FieldVisibility a = FieldVisibility(price: false, barcode: false);
      const FieldVisibility b = FieldVisibility(price: false, barcode: false);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(const FieldVisibility())));
    });
  });

  group('toJson / fromJson', () {
    test('自訂值往返一致', () {
      const FieldVisibility original = FieldVisibility(
        price: false,
        notes: false,
        barcode: false,
        tags: false,
      );

      final FieldVisibility restored = FieldVisibility.fromJson(
        original.toJson(),
      );

      expect(restored, equals(original));
    });

    test('預設值往返一致且 JSON 全為 true', () {
      const FieldVisibility original = FieldVisibility();

      final Map<String, Object> json = original.toJson();
      final FieldVisibility restored = FieldVisibility.fromJson(json);

      expect(restored, equals(original));
      for (final FieldKey key in FieldKey.values) {
        expect(json[key.name], isTrue, reason: '${key.name} 應為 true');
      }
    });

    test('未知 key 一律忽略，已知 key 正常還原', () {
      final FieldVisibility restored = FieldVisibility.fromJson(
        <String, Object?>{'price': false, 'unknownKey': false},
      );

      expect(restored.price, isFalse);
      // 未知 key 不影響其他欄位，一律回退預設（顯示）。
      expect(restored.warrantyDate, isTrue);
      expect(restored.tags, isTrue);
    });

    test('缺失或型別錯誤的值回退預設（顯示）', () {
      final FieldVisibility restored = FieldVisibility.fromJson(
        <String, Object?>{'price': 'not-a-bool', 'tags': 1},
      );

      expect(restored.price, isTrue);
      expect(restored.tags, isTrue);
    });
  });
}
