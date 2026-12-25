import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';

/// 快速 −／＋（FEFO）與 Undo 的單一入口。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// **並發規則：動作不可並發**——UI 的 −／＋ 為 modal 序列下的單一進行中
/// 動作（前一個動作未完成前不得再次觸發），`state` 的 Loading→Data/Error
/// 轉移以此為前提；回傳值（[QuantityChange]）由呼叫端立即安排 Undo
/// SnackBar，不會與下一個動作交錯。
///
/// 每個動作執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；
/// 例外轉為 `AsyncError`（不吞錯，UI 以觸發處的 SnackBar 呈現），例外另
/// 經 [FlutterError.reportError] 上報（library: `quick_quantity`），確保
/// 沒有監聽者時錯誤仍可見。
final quickQuantityProvider =
    AsyncNotifierProvider<QuickQuantityNotifier, void>(
      QuickQuantityNotifier.new,
    );

/// `base class`（可繼承、不可介面化實作）：測試以子類把 build 停在
/// loading，驗證 UI 的並發防護。
base class QuickQuantityNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// 快速 −（FEFO）：扣「最早到期且有庫存」批次 1 件。
  ///
  /// 成功回傳異動（供 Undo）；無可扣批次等失敗回傳 null，state 轉為
  /// [AsyncError]。物品沒有任何可用批次時 repository 拋
  /// [NoLotAvailableException]，呼叫端以此引導使用者「新增批次」，
  /// **不得自動建立批次**；批次存在但數量不足則為
  /// [InvalidQuantityException]。
  Future<QuantityChange?> consumeOne(String itemId) {
    return _run(() => ref.read(itemRepositoryProvider).consumeOneFefo(itemId));
  }

  /// 快速 ＋：加到「無到期日優先，否則最晚到期」的批次 1 件。
  ///
  /// 成功回傳異動（供 Undo）；物品沒有任何作用中批次時 repository 拋
  /// [NoLotAvailableException]（不自動建立批次），state 轉為
  /// [AsyncError]。
  Future<QuantityChange?> restockOne(String itemId) {
    return _run(() => ref.read(itemRepositoryProvider).restockOne(itemId));
  }

  /// 還原 [change]：以 note 為 `undo` 的 `ADJUST` 紀錄把批次數量設回
  /// `previousQuantity`，保留稽核軌跡。回傳是否成功。
  Future<bool> undo(QuantityChange change) async {
    final QuantityChange? applied = await _run<QuantityChange>(() async {
      await ref.read(itemRepositoryProvider).undoQuantityChange(change);
      return change;
    });
    return applied != null;
  }

  /// 統一執行殼：AsyncLoading → 動作 → AsyncData / AsyncError。
  ///
  /// 例外除了寫入 state，另經 [FlutterError.reportError] 上報（非
  /// `print`）：即使沒有任何監聽者，錯誤也不會靜默消失。
  Future<T?> _run<T>(Future<T> Function() action) async {
    state = const AsyncLoading<void>();
    try {
      final T result = await action();
      state = const AsyncData<void>(null);
      return result;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'quick_quantity',
          context: ErrorDescription('快速加減數量失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return null;
    }
  }
}
