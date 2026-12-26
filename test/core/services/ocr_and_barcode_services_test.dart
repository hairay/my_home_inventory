import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/services/local_barcode_service.dart';
import 'package:my_home_inventory/core/services/local_ocr_service.dart';

void main() {
  group('LocalOcrService', () {
    test('parseExpiry delegates to DateOcrParser (TC-OCR-01)', () {
      const service = LocalOcrService();
      final result = service.parseExpiry('有效日期 115.12.01');
      expect(result.expiryDate, DateTime(2026, 12, 1));
      expect(result.confidence, OcrConfidence.high);
      expect(result.needsConfirm, isTrue);
    });

    test(
      'extractText delegates to injected extractor and trims path',
      () async {
        String? receivedPath;
        final service = LocalOcrService(
          textExtractor: (path) async {
            receivedPath = path;
            return 'EXP 2027.01.02';
          },
        );
        expect(
          await service.extractText('  /tmp/label.jpg  '),
          'EXP 2027.01.02',
        );
        expect(receivedPath, '/tmp/label.jpg');
      },
    );

    test(
      'extractText rejects blank path and throws when unconfigured',
      () async {
        const service = LocalOcrService();
        await expectLater(service.extractText('   '), throwsArgumentError);
        await expectLater(
          service.extractText('/tmp/label.jpg'),
          throwsUnsupportedError,
        );
      },
    );
  });

  group('LocalBarcodeService', () {
    test('scanFromImage trims and deduplicates scanned codes', () async {
      final service = LocalBarcodeService(
        scanner: (path) async => <String>[
          ' 4710088412345 ',
          '',
          '4710088412345',
          '9789573317241',
        ],
      );
      expect(
        await service.scanFromImage('/tmp/item.jpg'),
        equals(<String>['4710088412345', '9789573317241']),
      );
    });

    test(
      'scanFromImage rejects blank path and throws when unconfigured',
      () async {
        const service = LocalBarcodeService();
        await expectLater(service.scanFromImage(''), throwsArgumentError);
        await expectLater(
          service.scanFromImage('/tmp/item.jpg'),
          throwsUnsupportedError,
        );
      },
    );
  });
}
