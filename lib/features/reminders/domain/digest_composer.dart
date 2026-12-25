/// 每日彙整通知的內容組成（PRD v1.3「每日彙整到期推播」）。
///
/// 通知內容於**排程時**由當下的待辦資料計算：已過期／快到期批次由
/// `classifyDueLots` 產出的卡片計數，低庫存物品直接計數。純邏輯、
/// 不觸碰資料庫與通知外掛。
library;

import 'package:my_home_inventory/core/interfaces/digest_summary.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';

/// 把待辦卡片組成每日彙整摘要：`expiredCount`／`expiringCount` 依
/// [DueLotCard.kind] 計數，`lowStockCount` 為 [lowStockItems] 的筆數。
DigestSummary composeDigest({
  required List<DueLotCard> dueLots,
  required List<LowStockItem> lowStockItems,
}) {
  int expiredCount = 0;
  int expiringCount = 0;
  for (final DueLotCard card in dueLots) {
    switch (card.kind) {
      case DueKind.expired:
        expiredCount++;
      case DueKind.expiringSoon:
        expiringCount++;
    }
  }
  return DigestSummary(
    expiredCount: expiredCount,
    expiringCount: expiringCount,
    lowStockCount: lowStockItems.length,
  );
}
