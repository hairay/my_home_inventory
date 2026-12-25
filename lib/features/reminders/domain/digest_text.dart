/// 每日彙整通知的內文文案（PRD v1.3「每日彙整到期推播」）。
///
/// 通知標題固定為「效期提醒」，內文由 [DigestSummary] 組成；全為 0
/// 時顯示「今天沒有待辦項目」。純函式、便於單元測試。
library;

import 'package:my_home_inventory/core/interfaces/digest_summary.dart';

/// 每日通知的標題。
const String kDailyDigestTitle = '效期提醒';

/// 把彙整摘要組成通知內文：`已過期 N 筆 · 快到期 M 筆 · 低庫存 K 項`；
/// 三項皆為 0 → `今天沒有待辦項目`。
String digestBody(DigestSummary summary) {
  final bool nothingToDo =
      summary.expiredCount == 0 &&
      summary.expiringCount == 0 &&
      summary.lowStockCount == 0;
  if (nothingToDo) {
    return '今天沒有待辦項目';
  }
  return '已過期 ${summary.expiredCount} 筆 · '
      '快到期 ${summary.expiringCount} 筆 · '
      '低庫存 ${summary.lowStockCount} 項';
}
