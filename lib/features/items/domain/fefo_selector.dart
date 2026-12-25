/// FEFO 選批規則（PRD §3.3：條列支援快速加減數量）。
///
/// * 快速 −（[pickForConsume]）扣「最早到期且有庫存」的批次；
///   無到期日者排最後；同到期日取 `updated_at` 最小者（先建者先出）。
/// * 快速 ＋（[pickForRestock]）加到「無到期日優先，否則最晚到期」的
///   批次；同到期日取 `updated_at` 最大者。
///
/// 到期日為資料庫的 `'YYYY-MM-DD'` ISO 字串，其字典序等同日期序，
/// 因此直接以字串比較即可正確排序。
library;

import 'package:my_home_inventory/core/database/app_database.dart';

/// 回傳應扣減的批次（最早到期且有庫存）；候選皆無庫存或清單為空時
/// 回傳 null（呼叫端不得因此自動建立批次）。
ItemLot? pickForConsume(List<ItemLot> lots) {
  ItemLot? best;
  for (final ItemLot lot in lots) {
    if (lot.quantity <= 0) {
      continue;
    }
    if (best == null || _consumesBefore(lot, best)) {
      best = lot;
    }
  }
  return best;
}

/// 回傳應補貨的批次（無到期日優先，否則最晚到期）；清單為空時回傳
/// null（呼叫端不得因此自動建立批次）。
///
/// 補貨不加語意於 0 庫存批次（已用完者）同樣成立：0 庫存批次若到期
/// 日最晚（或無到期日），新買的東西放入該批次仍符合「先舊後新」。
ItemLot? pickForRestock(List<ItemLot> lots) {
  ItemLot? best;
  for (final ItemLot lot in lots) {
    if (best == null || _restocksInto(lot, best)) {
      best = lot;
    }
  }
  return best;
}

/// [candidate] 是否比 [current] 更應被扣減。
bool _consumesBefore(ItemLot candidate, ItemLot current) {
  final String? candidateExpiry = candidate.expiryDate;
  final String? currentExpiry = current.expiryDate;
  if ((candidateExpiry == null) != (currentExpiry == null)) {
    // 有到期日者在前（無到期日排最後）。
    return candidateExpiry != null;
  }
  if (candidateExpiry != null && candidateExpiry != currentExpiry) {
    return candidateExpiry.compareTo(currentExpiry!) < 0;
  }
  // 同到期日（或皆無到期日）：取 updated_at 最小者。
  return candidate.updatedAt < current.updatedAt;
}

/// [candidate] 是否比 [current] 更應被補貨。
bool _restocksInto(ItemLot candidate, ItemLot current) {
  final String? candidateExpiry = candidate.expiryDate;
  final String? currentExpiry = current.expiryDate;
  if ((candidateExpiry == null) != (currentExpiry == null)) {
    // 無到期日者優先。
    return candidateExpiry == null;
  }
  if (candidateExpiry != null && candidateExpiry != currentExpiry) {
    return candidateExpiry.compareTo(currentExpiry!) > 0;
  }
  // 同到期日（或皆無到期日）：取 updated_at 最大者。
  return candidate.updatedAt > current.updatedAt;
}
