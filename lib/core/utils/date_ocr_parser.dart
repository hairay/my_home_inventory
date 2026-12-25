import '../interfaces/capability_interfaces.dart';

class _DateMatch {
  final int start;
  final DateTime date;
  const _DateMatch(this.start, this.date);
}

/// Pure Dart Taiwanese/SEA packaging expiry date parser.
/// Supports:
/// - AD 4-digit (2026.12.01 / 2026-12-01 / 2026年12月1日 / 20261201)
/// - AD 2-digit (26.08.15 -> 2026-08-15)
/// - Taiwan ROC 3-digit (100-199, e.g. 115.12.01 -> 2026-12-01)
/// - Thai Buddhist (2500-2699, e.g. 2569/05/20 -> 2026-05-20)
/// - Excludes MFG / LOT dates; returns null for year-month only.
class DateOcrParser {
  static const List<String> _expKeywords = [
    '有效期限',
    '有效日期',
    '賞味期限',
    '保存期限至',
    'BEST BEFORE',
    'USE BY',
    'BBE',
    'EXP',
  ];

  static const List<String> _excludeKeywords = [
    '製造日期',
    '生產日期',
    'MFG',
    'MFD',
    '批號',
    'LOT',
  ];

  static const List<String> _mfgKeywords = ['製造日期', '生產日期', 'MFG', 'MFD'];

  static final RegExp _datePattern = RegExp(
    r'(?:民國\s*)?(\d{2,4})[./\-年](\d{1,2})[./\-月](\d{1,2})日?|(?<!\d)(\d{4})(\d{2})(\d{2})(?!\d)',
  );

  static final RegExp _shelfLifePattern = RegExp(r'保存期限\s*(\d+)\s*個?月');

  static String _normalize(String input) {
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      if (rune >= 0xFF10 && rune <= 0xFF19) {
        buffer.writeCharCode(rune - 0xFEE0);
      } else if (rune == 0xFF0F) {
        buffer.write('/');
      } else if (rune == 0xFF0D) {
        buffer.write('-');
      } else if (rune == 0xFF0E) {
        buffer.write('.');
      } else if (rune == 0xFF1A) {
        buffer.write(':');
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString().toUpperCase();
  }

  static DateTime? _safeDate(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d);
    if (dt.year != y || dt.month != m || dt.day != d) return null;
    return dt;
  }

  static DateTime _addMonths(DateTime base, int months) {
    final total = (base.month - 1) + months;
    final y = base.year + total ~/ 12;
    final m = (total % 12) + 1;
    final isLeap = (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0));
    final daysInMonth = [
      31,
      isLeap ? 29 : 28,
      31,
      30,
      31,
      30,
      31,
      31,
      30,
      31,
      30,
      31,
    ][m - 1];
    final d = base.day <= daysInMonth ? base.day : daysInMonth;
    return DateTime(y, m, d);
  }

  static int? _lastKeywordIndex(String window, List<String> keywords) {
    int best = -1;
    for (final kw in keywords) {
      final idx = window.lastIndexOf(kw);
      if (idx > best) best = idx;
    }
    return best >= 0 ? best : null;
  }

  static String? _matchedKeyword(String window, List<String> keywords) {
    int best = -1;
    String? hit;
    for (final kw in keywords) {
      final idx = window.lastIndexOf(kw);
      if (idx > best) {
        best = idx;
        hit = kw;
      }
    }
    return hit;
  }

  static ParsedExpiryResult parse(String rawText) {
    final norm = _normalize(rawText);
    final matches = <_DateMatch>[];

    for (final m in _datePattern.allMatches(norm)) {
      final rawY = int.parse(m.group(1) ?? m.group(4)!);
      final rawM = int.parse(m.group(2) ?? m.group(5)!);
      final rawD = int.parse(m.group(3) ?? m.group(6)!);

      int y;
      if (rawY >= 100 && rawY <= 199) {
        y = rawY + 1911; // Taiwan ROC 3-digit
      } else if (rawY >= 2500 && rawY <= 2699) {
        y = rawY - 543; // Thai Buddhist
      } else if (rawY < 100) {
        y = 2000 + rawY; // 2-digit AD
      } else if (rawY >= 2000 && rawY <= 2099) {
        y = rawY;
      } else {
        continue;
      }

      final dt = _safeDate(y, rawM, rawD);
      if (dt != null) {
        matches.add(_DateMatch(m.start, dt));
      }
    }

    if (matches.isEmpty) {
      return const ParsedExpiryResult(
        expiryDate: null,
        confidence: OcrConfidence.low,
        needsConfirm: true,
      );
    }

    final expCandidates = <(DateTime, String?)>[];
    final mfgDates = <DateTime>[];
    final unknownCandidates = <DateTime>[];

    for (final item in matches) {
      final startWin = item.start - 14 >= 0 ? item.start - 14 : 0;
      final window = norm.substring(startWin, item.start);
      final expIdx = _lastKeywordIndex(window, _expKeywords) ?? -1;
      final excIdx = _lastKeywordIndex(window, _excludeKeywords) ?? -1;

      if (expIdx > excIdx) {
        expCandidates.add((item.date, _matchedKeyword(window, _expKeywords)));
      } else if (excIdx > expIdx) {
        if (_lastKeywordIndex(window, _mfgKeywords) != null) {
          mfgDates.add(item.date);
        }
      } else {
        unknownCandidates.add(item.date);
      }
    }

    if (expCandidates.isNotEmpty) {
      expCandidates.sort((a, b) => a.$1.compareTo(b.$1));
      final latest = expCandidates.last;
      return ParsedExpiryResult(
        expiryDate: latest.$1,
        confidence: OcrConfidence.high,
        needsConfirm: true,
        matchedKeyword: latest.$2,
      );
    }

    if (mfgDates.isNotEmpty && unknownCandidates.isEmpty) {
      final shelfMatch = _shelfLifePattern.firstMatch(norm);
      if (shelfMatch != null) {
        final months = int.parse(shelfMatch.group(1)!);
        return ParsedExpiryResult(
          expiryDate: _addMonths(mfgDates.first, months),
          confidence: OcrConfidence.low,
          needsConfirm: true,
          matchedKeyword: '保存期限推算',
        );
      }
      return const ParsedExpiryResult(
        expiryDate: null,
        confidence: OcrConfidence.low,
        needsConfirm: true,
        matchedKeyword: 'MFG_ONLY',
      );
    }

    if (unknownCandidates.length == 1) {
      return ParsedExpiryResult(
        expiryDate: unknownCandidates.first,
        confidence: OcrConfidence.medium,
        needsConfirm: true,
      );
    }

    if (unknownCandidates.length > 1) {
      unknownCandidates.sort();
      return ParsedExpiryResult(
        expiryDate: unknownCandidates.last,
        confidence: OcrConfidence.low,
        needsConfirm: true,
      );
    }

    return const ParsedExpiryResult(
      expiryDate: null,
      confidence: OcrConfidence.low,
      needsConfirm: true,
    );
  }
}
