import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/utils/iso_date.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/due_card.dart';
import 'package:my_home_inventory/features/items/domain/due_card_classifier.dart';

/// 「今天」（`clockProvider.now()` 的日曆日，UTC 00:00 截斷）。
///
/// 首頁待辦卡片與「明天再提醒」共用同一時間來源；測試以 FixedClock
/// 覆寫 `clockProvider` 即可改變今天。**禁止改用 `DateTime.now()`**。
final todayProvider = Provider<DateTime>((Ref ref) {
  final DateTime now = ref.watch(clockProvider).now();
  return DateTime.utc(now.year, now.month, now.day);
});

/// 首頁待辦的到期卡片（已過期在前、快到期在後；見
/// `classifyDueLots`）。上層 watch `watchDueLotCandidates` 的 live
/// query，資料變動後自動發出新值；「今天」改變時整條 stream 重建。
final dueLotCardsProvider = StreamProvider<List<DueLotCard>>((Ref ref) {
  final DateTime today = ref.watch(todayProvider);
  return ref
      .watch(itemRepositoryProvider)
      .watchDueLotCandidates(todayIso: formatIsoDate(today))
      .map(
        (List<DueLotCandidate> candidates) =>
            classifyDueLots(candidates, now: today),
      );
});

/// 首頁待辦的低庫存物品（`min_quantity` 非 null 且作用中批次總量 ≤
/// 門檻）；補貨／扣減後自動發出新值。
final lowStockItemsProvider = StreamProvider<List<LowStockItem>>((Ref ref) {
  return ref.watch(itemRepositoryProvider).watchLowStockItems();
});
