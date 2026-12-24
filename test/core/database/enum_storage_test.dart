import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';

void main() {
  group('enum storage values 與 DDL CHECK 清單一致', () {
    test('node_type：SPACE / CONTAINER', () {
      expect(NodeType.values.map((value) => value.storageValue).toSet(), {
        'SPACE',
        'CONTAINER',
      });
      for (final value in NodeType.values) {
        expect(NodeTypeStorage.fromStorage(value.storageValue), value);
      }
    });

    test('template_type：8 大空間範本', () {
      expect(TemplateType.values.map((value) => value.storageValue).toSet(), {
        'FRIDGE',
        'PANTRY',
        'BOOKSHELF',
        'CLOSET',
        'MEDS',
        'MOVING_BOX',
        'COLLECTION',
        'CUSTOM',
      });
      for (final value in TemplateType.values) {
        expect(TemplateTypeStorage.fromStorage(value.storageValue), value);
      }
    });

    test('media_type：IMAGE / PDF_ATTACHMENT', () {
      expect(MediaType.values.map((value) => value.storageValue).toSet(), {
        'IMAGE',
        'PDF_ATTACHMENT',
      });
      for (final value in MediaType.values) {
        expect(MediaTypeStorage.fromStorage(value.storageValue), value);
      }
    });

    test('identifiers.target_type：NODE / ITEM', () {
      expect(
        IdentifierTargetType.values.map((value) => value.storageValue).toSet(),
        {'NODE', 'ITEM'},
      );
      for (final value in IdentifierTargetType.values) {
        expect(
          IdentifierTargetTypeStorage.fromStorage(value.storageValue),
          value,
        );
      }
    });

    test('identifiers.kind：QR / NFC_UID', () {
      expect(IdentifierKind.values.map((value) => value.storageValue).toSet(), {
        'QR',
        'NFC_UID',
      });
      for (final value in IdentifierKind.values) {
        expect(IdentifierKindStorage.fromStorage(value.storageValue), value);
      }
    });

    test('barcode_cache.source：USER / OPEN_FOOD_FACTS / OPEN_LIBRARY / GOOGLE_BOOKS', () {
      expect(BarcodeSource.values.map((value) => value.storageValue).toSet(), {
        'USER',
        'OPEN_FOOD_FACTS',
        'OPEN_LIBRARY',
        'GOOGLE_BOOKS',
      });
      for (final value in BarcodeSource.values) {
        expect(BarcodeSourceStorage.fromStorage(value.storageValue), value);
      }
    });

    test('inventory_logs.action_type：9 種稽核動作', () {
      expect(
        InventoryActionType.values.map((value) => value.storageValue).toSet(),
        {
          'CREATE',
          'UPDATE',
          'MOVE',
          'CONSUME',
          'RESTOCK',
          'ADJUST',
          'MERGE',
          'SOFT_DELETE',
          'RESTORE',
        },
      );
      for (final value in InventoryActionType.values) {
        expect(
          InventoryActionTypeStorage.fromStorage(value.storageValue),
          value,
        );
      }
    });

    test('ocr_confidence：HIGH / MEDIUM / LOW（重用 capability enum）', () {
      expect(OcrConfidence.values.map((value) => value.storageValue).toSet(), {
        'HIGH',
        'MEDIUM',
        'LOW',
      });
      for (final value in OcrConfidence.values) {
        expect(OcrConfidenceStorage.fromStorage(value.storageValue), value);
      }
    });

    test('fromStorage 對未知儲存值拋出 ArgumentError', () {
      expect(() => NodeTypeStorage.fromStorage('FOO'), throwsArgumentError);
      expect(() => TemplateTypeStorage.fromStorage('FOO'), throwsArgumentError);
      expect(() => MediaTypeStorage.fromStorage('FOO'), throwsArgumentError);
      expect(
        () => IdentifierTargetTypeStorage.fromStorage('FOO'),
        throwsArgumentError,
      );
      expect(
        () => IdentifierKindStorage.fromStorage('FOO'),
        throwsArgumentError,
      );
      expect(
        () => BarcodeSourceStorage.fromStorage('FOO'),
        throwsArgumentError,
      );
      expect(
        () => InventoryActionTypeStorage.fromStorage('FOO'),
        throwsArgumentError,
      );
      expect(
        () => OcrConfidenceStorage.fromStorage('FOO'),
        throwsArgumentError,
      );
    });
  });
}
