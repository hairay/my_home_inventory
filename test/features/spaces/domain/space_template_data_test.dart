import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';

void main() {
  group('kSpaceTemplateData', () {
    test('恰為 8 個範本', () {
      expect(kSpaceTemplateData, hasLength(8));
    });

    test('涵蓋全部 TemplateType，且每個型別恰出現一次', () {
      expect(
        kSpaceTemplateData.map((SpaceTemplateData t) => t.type).toSet(),
        equals(TemplateType.values.toSet()),
      );
      expect(
        kSpaceTemplateData.map((SpaceTemplateData t) => t.type).toSet().length,
        kSpaceTemplateData.length,
        reason: '每個 TemplateType 恰一個範本',
      );
    });

    test('label 唯一', () {
      expect(
        kSpaceTemplateData.map((SpaceTemplateData t) => t.label).toSet(),
        hasLength(kSpaceTemplateData.length),
      );
    });

    test('defaultName 皆非空白', () {
      for (final SpaceTemplateData template in kSpaceTemplateData) {
        expect(
          template.defaultName.trim(),
          isNotEmpty,
          reason: 'template ${template.type.name} 的 defaultName 不得為空白',
        );
      }
    });

    test('colorHex 皆為 #RRGGBB 格式', () {
      for (final SpaceTemplateData template in kSpaceTemplateData) {
        expect(
          isValidColorHex(template.colorHex),
          isTrue,
          reason: 'template ${template.type.name} 的顏色應為 #RRGGBB',
        );
      }
    });

    test('iconName 識別字與 template_type 儲存值一致', () {
      for (final SpaceTemplateData template in kSpaceTemplateData) {
        expect(template.iconName, template.type.storageValue);
      }
    });

    test('自訂範本的 defaultName 為「新空間」', () {
      expect(spaceTemplateDataFor(TemplateType.custom).defaultName, '新空間');
    });
  });

  group('spaceTemplateDataFor', () {
    for (final TemplateType type in TemplateType.values) {
      test('spaceTemplateDataFor(${type.name}) 可解析且型別相符', () {
        expect(spaceTemplateDataFor(type).type, type);
      });
    }
  });

  group('isValidColorHex', () {
    test('合法 #RRGGBB 回傳 true（含小寫十六進位）', () {
      expect(isValidColorHex('#42A5F5'), isTrue);
      expect(isValidColorHex('#42a5f5'), isTrue);
      expect(isValidColorHex('#000000'), isTrue);
      expect(isValidColorHex('#FFFFFF'), isTrue);
    });

    test('非法格式回傳 false', () {
      expect(isValidColorHex('#GGGGGG'), isFalse, reason: '非十六進位字元');
      expect(isValidColorHex('42A5F5'), isFalse, reason: '缺少 #');
      expect(isValidColorHex(''), isFalse, reason: '空字串');
      expect(isValidColorHex('#42A5F'), isFalse, reason: '長度不足');
      expect(isValidColorHex('#42A5F55'), isFalse, reason: '長度超過');
      expect(isValidColorHex('#42A5F5F5'), isFalse, reason: '不支援含 alpha');
    });
  });
}
