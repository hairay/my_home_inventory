/// 純日期欄位的 ISO-8601 轉換工具（DATABASE_DESIGN.md：時間格式）。
///
/// 資料庫的純日期欄位（`item_lots.purchase_date`、`item_lots.expiry_date`，
/// 以及 items 的保固／借出日期）一律以 `TEXT` 儲存 `'YYYY-MM-DD'`；
/// 寫入前必須經 [formatIsoDate]，讀回解析必須經 [parseIsoDate]，
/// 嚴禁以字串內拼湊日期。讀取端對歷史壞值的寬容解析見
/// [tryParseIsoDateLenient]。
library;

import 'package:flutter/foundation.dart';

/// 將 [date]（取其年月日欄位，建議傳入 UTC）格式化為 `'YYYY-MM-DD'`，
/// 月與日補零至兩位。
String formatIsoDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year.toString().padLeft(4, '0')}-$month-$day';
}

/// 嚴格解析 `'YYYY-MM-DD'`：必須為四位年、兩位月、兩位日，
/// 且必須是真實存在的曆法日期（拒絕 `2024-2-3`、`2024/02/03`、`2024-13-01`、
/// `2024-02-30` 等）；年份須 ≥ 1（Dart DateTime 不支援 year 0，
/// `0000-01-01` 同樣拋出 [FormatException]）。
DateTime parseIsoDate(String value) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) {
    throw FormatException('非合法 ISO 純日期（應為 YYYY-MM-DD）：', value);
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (year < 1) {
    // 先行擋下 year 0（如 0000-01-01），避免 DateTime 建構子拋出
    // ArgumentError 而非本函式的 FormatException 契約。
    throw FormatException('非合法年份（須 ≥ 1）：', value);
  }
  // 以 UTC 建構避免時區位移造成日界改變；溢出的組合（如 13 月、2 月 30 日）
  // 會被 DateTime 正規化到其他日期，來回欄位不一致即代表不合法。
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    throw FormatException('非合法曆法日期：', value);
  }
  return parsed;
}

/// 讀取／呈現端的安全解析：[raw] 為 null → null；格式壞的值（歷史資料、
/// 外部匯入）經 [FlutterError.reportError] 上報（library: `iso_date`，
/// 非靜默）並回傳 null（視為無日期），不讓單筆壞資料擊垮整個查詢或頁面。
///
/// 寫入仍必須經 [formatIsoDate]、嚴格讀回經 [parseIsoDate]；本函式僅供
/// 「壞值可容忍」的讀取場景（如批次到期日聚合、批次列顯示）。
DateTime? tryParseIsoDateLenient(String? raw) {
  final String? value = raw;
  if (value == null) {
    return null;
  }
  try {
    return parseIsoDate(value);
  } on FormatException catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'iso_date',
        context: ErrorDescription('解析 ISO 純日期失敗，視為無日期'),
      ),
    );
    return null;
  }
}
