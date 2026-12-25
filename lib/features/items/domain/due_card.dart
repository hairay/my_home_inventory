import 'package:my_home_inventory/core/database/app_database.dart';

/// 首頁待辦卡片的類型（PRD §3 頁面 1：已過期／快到期／低庫存）。
///
/// 判定規則與 `ExpiryStatus` 一致：`expired` = 到期日 < 今天；
/// `expiringSoon` = 今天 ≤ 到期日 ≤ 今天 + 物品自訂提醒門檻
/// （未設定時用 `kDefaultRemindDaysBefore`）。低庫存不屬於本列舉，
/// 由 [LowStockItem] 獨立表達。
enum DueKind {
  /// 已過期（到期日 < 今天）。
  expired,

  /// 快到期（今天 ≤ 到期日 ≤ 今天 + 提醒門檻；到期當天即快到期）。
  expiringSoon,
}

/// 待辦（到期）批次的原始候選資料。
///
/// 由 `ItemRepository.watchDueLotCandidates` 以 live query 產出：作用中
/// 物品之作用中批次、數量 > 0、有到期日、未被延後（`snooze_until` 為
/// null 或 ≤ 今天）。分類器 `classifyDueLots` 再依「今天」與物品提醒
/// 門檻歸類為 [DueLotCard]（過期／快到期）或排除（尚未進入提醒範圍）。
final class DueLotCandidate {
  /// 該批次（作用中、數量 > 0、含 `snooze_until`）。
  final ItemLot lot;

  /// 批次所屬的作用中物品主檔（含 `remind_days_before`）。
  final Item item;

  /// 批次到期日（由 `tryParseIsoDateLenient` 寬容解析；壞值候選已在
  /// repository 端排除，不會進入本清單）。
  final DateTime expiryDate;

  /// 物品所在位置的麵包屑（來自 `items_fts.location_path`；查無索引
  /// 列時為空字串，呼叫端以空字串視為「不顯示」）。
  final String? locationPath;

  const DueLotCandidate({
    required this.lot,
    required this.item,
    required this.expiryDate,
    this.locationPath,
  });
}

/// 首頁待辦區的單一到期卡片（批次層級）：左滑＝該批次用完（僅影響本
/// 批次，TC-LOT-01）、右滑＝明天再提醒（`snooze_until`）。
final class DueLotCard {
  /// 原始候選（批次、物品、到期日、位置）。
  final DueLotCandidate candidate;

  /// 已過期／快到期。
  final DueKind kind;

  /// 距到期日的日曆日數（負數＝已過 N 天、0＝今天到期）。
  final int daysUntil;

  const DueLotCard({
    required this.candidate,
    required this.kind,
    required this.daysUntil,
  });
}

/// 低庫存物品卡片：物品 `min_quantity` 非 null 且作用中批次總量 ≤ 門檻。
/// 點擊進物品詳情，無滑動動作。
final class LowStockItem {
  /// 物品主檔（作用中）。
  final Item item;

  /// 作用中批次的數量總和（無批次時為 0）。
  final double totalQuantity;

  /// 低庫存門檻（`items.min_quantity`，查詢條件保證非 null）。
  final double minQuantity;

  /// 位置麵包屑（同 [DueLotCandidate.locationPath]）。
  final String? locationPath;

  const LowStockItem({
    required this.item,
    required this.totalQuantity,
    required this.minQuantity,
    this.locationPath,
  });
}
