import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/utils/iso_date.dart';

void main() {
  group('formatIsoDate', () {
    test('月與日補零為兩位', () {
      expect(formatIsoDate(DateTime.utc(2026, 1, 5)), '2026-01-05');
      expect(formatIsoDate(DateTime.utc(2026, 12, 31)), '2026-12-31');
    });

    test('閏日 2024-02-29 正確格式化', () {
      expect(formatIsoDate(DateTime.utc(2024, 2, 29)), '2024-02-29');
    });

    test('年份補零至四位', () {
      expect(formatIsoDate(DateTime.utc(987, 3, 2)), '0987-03-02');
    });
  });

  group('parseIsoDate', () {
    test('合法日期解析為 UTC 午夜', () {
      final parsed = parseIsoDate('2026-01-05');
      expect(parsed, DateTime.utc(2026, 1, 5));
      expect(parsed.year, 2026);
      expect(parsed.month, 1);
      expect(parsed.day, 5);
    });

    test('閏日 2024-02-29 可解析；平年 2023-02-29 拒絕', () {
      expect(parseIsoDate('2024-02-29'), DateTime.utc(2024, 2, 29));
      expect(() => parseIsoDate('2023-02-29'), throwsA(isA<FormatException>()));
    });

    test('往返一致', () {
      const samples = ['2026-01-05', '2026-12-31', '2024-02-29', '1999-06-08'];
      for (final sample in samples) {
        expect(formatIsoDate(parseIsoDate(sample)), sample);
      }
    });

    test('非補零 2024-2-3 拋出 FormatException', () {
      expect(() => parseIsoDate('2024-2-3'), throwsA(isA<FormatException>()));
    });

    test('斜線格式 2024/02/03 拋出 FormatException', () {
      expect(() => parseIsoDate('2024/02/03'), throwsA(isA<FormatException>()));
    });

    test('月份 13（2024-13-01）拋出 FormatException', () {
      expect(() => parseIsoDate('2024-13-01'), throwsA(isA<FormatException>()));
    });

    test('日 32 與 2024-04-31 拋出 FormatException', () {
      expect(() => parseIsoDate('2024-01-32'), throwsA(isA<FormatException>()));
      expect(() => parseIsoDate('2024-04-31'), throwsA(isA<FormatException>()));
    });

    test('空字串與多餘時間部分拋出 FormatException', () {
      expect(() => parseIsoDate(''), throwsA(isA<FormatException>()));
      expect(
        () => parseIsoDate('2026-01-05T00:00:00'),
        throwsA(isA<FormatException>()),
      );
    });

    test('年份 0（0000-01-01）拋出 FormatException；年份 1（0001-01-01）可解析', () {
      // Dart DateTime 不支援 year 0；契約上應拋 FormatException 而非
      // ArgumentError。
      expect(() => parseIsoDate('0000-01-01'), throwsA(isA<FormatException>()));
      expect(parseIsoDate('0001-01-01'), DateTime.utc(1, 1, 1));
      expect(formatIsoDate(DateTime.utc(1, 1, 1)), '0001-01-01');
    });
  });

  group('tryParseIsoDateLenient', () {
    test('null → null（不上報）', () {
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      expect(tryParseIsoDateLenient(null), isNull);
      expect(reported, isEmpty);
    });

    test('合法值回傳與 parseIsoDate 相同的結果（不上報）', () {
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      expect(tryParseIsoDateLenient('2026-01-05'), DateTime.utc(2026, 1, 5));
      expect(tryParseIsoDateLenient('2024-02-29'), DateTime.utc(2024, 2, 29));
      expect(reported, isEmpty);
    });

    test('壞值回 null 並經 FlutterError.reportError 上報（library: iso_date）', () {
      final List<FlutterErrorDetails> reported = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        reported.add(details);
      };
      addTearDown(() => FlutterError.onError = original);

      for (final String bad in <String>[
        'not-a-date',
        '2024-2-3',
        '2024-13-01',
        '',
      ]) {
        expect(tryParseIsoDateLenient(bad), isNull, reason: '輸入「$bad」');
      }
      expect(reported, hasLength(4));
      for (final FlutterErrorDetails details in reported) {
        expect(details.library, 'iso_date');
      }
    });
  });
}
