import 'package:flutter_test/flutter_test.dart';
import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';
import 'package:my_home_inventory/core/utils/date_ocr_parser.dart';

void main() {
  group('DateOcrParser (TC-OCR-01 ~ TC-OCR-08)', () {
    test('TC-OCR-01: Taiwan ROC 3-digit date with keyword', () {
      final res = DateOcrParser.parse('有效日期 115.12.01');
      expect(res.expiryDate, DateTime(2026, 12, 1));
      expect(res.confidence, OcrConfidence.high);
      expect(res.needsConfirm, isTrue);
    });

    test('TC-OCR-02: Thai Buddhist year', () {
      final res = DateOcrParser.parse('EXP 2569/05/20');
      expect(res.expiryDate, DateTime(2026, 5, 20));
    });

    test('TC-OCR-03: Keyword priority over MFG', () {
      final res = DateOcrParser.parse('MFG 2026.01.10 EXP 2027.01.09');
      expect(res.expiryDate, DateTime(2027, 1, 9));
    });

    test('TC-OCR-04: Leap year validation', () {
      expect(
        DateOcrParser.parse('2024.02.29').expiryDate,
        DateTime(2024, 2, 29),
      );
      expect(DateOcrParser.parse('2026.02.29').expiryDate, isNull);
    });

    test('TC-OCR-05: Two-digit AD year', () {
      final res = DateOcrParser.parse('26.08.15');
      expect(res.expiryDate, DateTime(2026, 8, 15));
      expect(res.confidence, OcrConfidence.medium);
    });

    test('TC-OCR-06: Year-month only returns null', () {
      expect(DateOcrParser.parse('賞味期限 2026.12').expiryDate, isNull);
    });

    test('TC-OCR-07: Exclude LOT date', () {
      final res = DateOcrParser.parse(
        'MFG 2026.12.01 EXP 2027.12.01 LOT 2028.01.01',
      );
      expect(res.expiryDate, DateTime(2027, 12, 1));
    });

    test('TC-OCR-08: Estimate from MFG + shelf life months', () {
      final res = DateOcrParser.parse('製造日期 2026.01.10 保存期限 18 個月');
      expect(res.expiryDate, DateTime(2027, 7, 10));
      expect(res.confidence, OcrConfidence.low);
    });

    test('8-digit date matches standalone but ignores barcode substrings', () {
      expect(
        DateOcrParser.parse('EXP 20261201').expiryDate,
        DateTime(2026, 12, 1),
      );
      expect(DateOcrParser.parse('4712026120199').expiryDate, isNull);
    });
  });
}
