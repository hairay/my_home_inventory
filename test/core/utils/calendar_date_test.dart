import 'package:flutter_test/flutter_test.dart';

import 'package:my_home_inventory/core/utils/calendar_date.dart';

void main() {
  group('calendarDate', () {
    test('本地 instant：取本地年月日、保留本地旗標（23:30 仍屬當日）', () {
      final DateTime local = DateTime(2026, 1, 15, 23, 30);
      final DateTime day = calendarDate(local);

      expect(day.isUtc, isFalse);
      expect(day.year, 2026);
      expect(day.month, 1);
      expect(day.day, 15);
      expect(day.hour, 0);
      expect(day.minute, 0);
    });

    test('UTC instant：取 UTC 年月日、保留 UTC 旗標', () {
      final DateTime utc = DateTime.utc(2026, 1, 15, 23, 30);
      final DateTime day = calendarDate(utc);

      expect(day.isUtc, isTrue);
      expect(day.year, 2026);
      expect(day.month, 1);
      expect(day.day, 15);
    });
  });

  group('nextCalendarDate（曆法加一）', () {
    test('一般次日', () {
      final DateTime next = nextCalendarDate(
        calendarDate(DateTime(2026, 1, 15, 23, 30)),
      );
      expect(next.year, 2026);
      expect(next.month, 1);
      expect(next.day, 16);
    });

    test('跨月：1/31 → 2/1', () {
      final DateTime next = nextCalendarDate(
        calendarDate(DateTime(2026, 1, 31, 23, 59)),
      );
      expect(next.year, 2026);
      expect(next.month, 2);
      expect(next.day, 1);
    });

    test('跨年：12/31 → 次年 1/1', () {
      final DateTime next = nextCalendarDate(
        calendarDate(DateTime(2026, 12, 31, 23, 59)),
      );
      expect(next.year, 2027);
      expect(next.month, 1);
      expect(next.day, 1);
    });

    test('閏年：2024/2/28 → 2/29 → 3/1；非閏年 2023/2/28 → 3/1', () {
      final DateTime leapDay = nextCalendarDate(
        calendarDate(DateTime(2024, 2, 28)),
      );
      expect(leapDay.month, 2);
      expect(leapDay.day, 29);

      final DateTime afterLeap = nextCalendarDate(leapDay);
      expect(afterLeap.month, 3);
      expect(afterLeap.day, 1);

      final DateTime nonLeap = nextCalendarDate(
        calendarDate(DateTime(2023, 2, 28)),
      );
      expect(nonLeap.month, 3);
      expect(nonLeap.day, 1);
    });
  });
}
