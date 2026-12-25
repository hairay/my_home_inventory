import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/drift_node_repository.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';
import 'package:my_home_inventory/features/spaces/presentation/space_template.dart';

import '../../../helpers/fixed_clock.dart';
import '../../../helpers/test_database.dart';

/// 與 repository 測試一致的固定時間。
final DateTime _t1 = DateTime.utc(2026, 1, 15, 8, 30);

void main() {
  group('templateIcon / templateColor', () {
    for (final TemplateType type in TemplateType.values) {
      test('templateIcon(${type.name}) 可解析（Material 圖示）', () {
        expect(templateIcon(type), isA<IconData>());
        expect(templateIcon(type).codePoint, isNonZero);
      });

      test('templateColor(${type.name}) 取自範本 colorHex 定義', () {
        expect(
          templateColor(type),
          parseColorHex(spaceTemplateDataFor(type).colorHex),
        );
      });
    }
  });

  group('parseColorHex', () {
    test('合法 #RRGGBB 解析為不透明顏色', () {
      expect(parseColorHex('#42A5F5'), isA<Color>());
      expect(parseColorHex('#42A5F5').a, 1.0);
      expect(parseColorHex('#42A5F5'), parseColorHex('#42a5f5'));
    });

    test('非法格式 → ArgumentError（負向）', () {
      expect(() => parseColorHex('#GGGGGG'), throwsArgumentError);
      expect(() => parseColorHex('42A5F5'), throwsArgumentError);
      expect(() => parseColorHex(''), throwsArgumentError);
    });
  });

  group('resolveNodeIcon / resolveNodeColor', () {
    test('未覆寫時依 template_type 解析範本圖示與顏色', () async {
      final db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final Node node = await repo.createSpace('冰箱', TemplateType.fridge);

      expect(resolveNodeIcon(node), templateIcon(TemplateType.fridge));
      expect(resolveNodeColor(node), templateColor(TemplateType.fridge));
    });

    test('icon_name / color_hex 覆寫優先於範本預設', () async {
      final db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final Node node = await repo.createSpace(
        '改裝冰箱',
        TemplateType.fridge,
        iconName: 'BOOKSHELF',
        colorHex: '#123456',
      );

      expect(resolveNodeIcon(node), templateIcon(TemplateType.bookshelf));
      expect(resolveNodeColor(node), parseColorHex('#123456'));
    });

    test('color_hex 非法 → 退回範本顏色並經 FlutterError.reportError 上報', () async {
      final db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final Node space = await repo.createSpace('廚房', TemplateType.pantry);
      // 寫入邊界會拒絕非法值，壞資料以 SQL 直接注入模擬（如還原備份）。
      await db.customStatement(
        "UPDATE nodes SET color_hex = '#GGGGGG' WHERE id = ?",
        [space.id],
      );
      final Node corrupted = (await repo.getNode(space.id))!;

      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      final Color color = resolveNodeColor(corrupted);

      // 不拋出：退回範本顏色。
      expect(color, templateColor(TemplateType.pantry));
      // 不靜默：經 reportError 上報。
      expect(reported, hasLength(1));
      expect(reported.single.library, 'space_template');
    });

    test('color_hex 為 null → 退回範本顏色且不上報', () async {
      final db = createTestDatabase();
      final DriftNodeRepository repo = DriftNodeRepository(
        db,
        clock: FixedClock(_t1),
      );
      final Node node = await repo.createSpace('客廳', TemplateType.custom);

      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      expect(resolveNodeColor(node), templateColor(TemplateType.custom));
      expect(reported, isEmpty);
    });
  });
}
