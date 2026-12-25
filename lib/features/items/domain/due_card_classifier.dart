/// 首頁待辦卡片的歸類與排序（PRD §3 頁面 1「首頁（今日動態）」、US-03）。
///
/// * 判定：到期日 < 今天 → 已過期；今天 ≤ 到期日 ≤ 今天 + 物品自訂
///   提醒門檻（未設定時 `kDefaultRemindDaysBefore`）→ 快到期；其餘
///   （尚未進入提醒範圍）排除。
/// * 排序：已過期在前（越早到期越前）、快到期在後（到期日越近越前）；
///   同到期日以物品名稱、物品 id、批次 id 收尾（與專案既有清單排序
///   慣例一致）。
///
/// 純邏輯、不觸碰資料庫；「今天」由呼叫端注入（`clockProvider`），
/// 禁止使用 `DateTime.now()`。
library;

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/items/domain/expiry_status.dart';

/// 把 [candidates] 歸類為已過期／快到期的待辦卡片。
///
/// 門檻取物品 `remindDaysBefore`，未設定時退回 [kDefaultRemindDaysBefore]
/// （與 `expiryStatusForItem` 同一規則）；日期比較以日曆日為單位
/// （[daysUntil]），「今天到期」屬快到期而非已過期。
List<DueLotCard> classifyDueLots(
  Iterable<DueLotCandidate> candidates, {
  required DateTime now,
}) {
  final List<DueLotCard> cards = <DueLotCard>[];
  for (final DueLotCandidate candidate in candidates) {
    final int days = daysUntil(candidate.expiryDate, now);
    final int remindDays =
        candidate.item.remindDaysBefore ?? kDefaultRemindDaysBefore;
    final DueKind? kind;
    if (days < 0) {
      kind = DueKind.expired;
    } else if (days <= remindDays) {
      kind = DueKind.expiringSoon;
    } else {
      kind = null; // 尚未進入提醒範圍，排除。
    }
    if (kind != null) {
      cards.add(DueLotCard(candidate: candidate, kind: kind, daysUntil: days));
    }
  }
  cards.sort(_compareCards);
  return cards;
}

/// 排序：kind（expired 在前）→ 距到期日（越近越前）→ 物品名稱 →
/// 物品 id → 批次 id（同物品同日多批次的收尾，順序完全穩定）。
int _compareCards(DueLotCard a, DueLotCard b) {
  // DueKind 的列舉順序即為排序順序（expired=0 < expiringSoon=1）。
  final int byKind = a.kind.index.compareTo(b.kind.index);
  if (byKind != 0) {
    return byKind;
  }
  final int byDays = a.daysUntil.compareTo(b.daysUntil);
  if (byDays != 0) {
    return byDays;
  }
  final int byName = a.candidate.item.name.compareTo(b.candidate.item.name);
  if (byName != 0) {
    return byName;
  }
  final int byItemId = a.candidate.item.id.compareTo(b.candidate.item.id);
  if (byItemId != 0) {
    return byItemId;
  }
  return a.candidate.lot.id.compareTo(b.candidate.lot.id);
}
