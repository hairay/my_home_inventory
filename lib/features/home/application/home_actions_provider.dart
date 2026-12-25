import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/features/home/application/home_providers.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';

/// 首頁待辦卡片的動作（左滑「用完」與其 Undo、右滑「明天再提醒」與其
/// Undo）的單一入口。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// **並發規則：動作不可並發**——本 notifier 以進行中旗標強制序列化：
/// 已有動作進行時，新呼叫直接回傳 null／false（不排隊），既不重複
/// 寫入也不覆蓋進行中的 state；滑動動作是單一進行中的序列流程，以此
/// 保證 state 的 Loading→Data/Error 轉移不交錯。
///
/// 每個動作執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；
/// 例外轉為 `AsyncError`（不吞錯，UI 以 `ref.listen` 呈現 SnackBar），
/// 例外另經 [FlutterError.reportError] 上報（library: `home_actions`），
/// 確保沒有監聽者時錯誤仍可見。
final homeActionsProvider = AsyncNotifierProvider<HomeActionsNotifier, void>(
  HomeActionsNotifier.new,
);

final class HomeActionsNotifier extends AsyncNotifier<void> {
  /// 是否有動作進行中（強制序列化的進入閘門）。
  bool _actionInFlight = false;

  @override
  Future<void> build() async {}

  /// 左滑「用完」：把該批次數量設為 0（`markLotConsumed`，**僅影響該
  /// 批次**，TC-LOT-01）。成功回傳異動（供 Undo）；批次已為 0（no-op）、
  /// 動作失敗（含批次不存在）或有動作進行中回傳 null，失敗時 state
  /// 轉為 AsyncError。
  Future<QuantityChange?> consumeLotAll(String lotId) {
    return _run<QuantityChange?>(
      () => ref.read(itemRepositoryProvider).markLotConsumed(lotId),
    );
  }

  /// Undo「用完」（[consumeLotAll] 的對稱 API）：以 note 為 `undo` 的
  /// `ADJUST` 紀錄把批次數量設回 `change.previousQuantity`，保留完整
  /// 稽核軌跡。回傳是否成功；有動作進行中回傳 false。
  ///
  /// 供只持有 `homeActionsProvider` 的呼叫端使用。首頁卡片 Undo
  /// SnackBar 的「復原」走 `showQuantityChangeSnackBarOn`（經
  /// `QuickQuantityNotifier.undo`），兩條路徑最終都呼叫
  /// `ItemRepository.undoQuantityChange`，寫入相同的稽核紀錄。
  Future<bool> undoConsume(QuantityChange change) async {
    final QuantityChange? applied = await _run<QuantityChange>(() async {
      await ref.read(itemRepositoryProvider).undoQuantityChange(change);
      return change;
    });
    return applied != null;
  }

  /// 右滑「明天再提醒」：把 `snooze_until` 設為「明天」（由
  /// `todayProvider` 推算，UTC 曆法加一日；不使用 `DateTime.now()`，
  /// App 回前景時 `todayProvider` 已被重新計算）。回傳是否成功；批次
  /// 不存在時 repository 拋 `EntityNotFoundException`（→ false +
  /// AsyncError），資料庫不變；有動作進行中回傳 false。
  Future<bool> snoozeTomorrow(String lotId) {
    return _runFlag(() {
      final DateTime today = ref.read(todayProvider);
      final DateTime tomorrow = DateTime.utc(
        today.year,
        today.month,
        today.day + 1,
      );
      return ref.read(itemRepositoryProvider).snoozeLotUntil(lotId, tomorrow);
    });
  }

  /// Undo「明天再提醒」：清除批次的 `snooze_until`（`clearSnooze`）。
  /// 回傳是否成功；有動作進行中回傳 false。
  Future<bool> undoSnooze(String lotId) {
    return _runFlag(() => ref.read(itemRepositoryProvider).clearSnooze(lotId));
  }

  /// 布林回傳版的執行殼：成功 true、失敗 false（例外細節保留在
  /// AsyncError state 與 [FlutterError.reportError]）。
  Future<bool> _runFlag(Future<void> Function() action) async {
    final bool? ok = await _run<bool>(() async {
      await action();
      return true;
    });
    return ok ?? false;
  }

  /// 統一執行殼：AsyncLoading → 動作 → AsyncData / AsyncError。
  ///
  /// 進行中旗標強制序列化：已有動作進行時直接回傳 null（不排隊、
  /// 不重複寫入、不覆蓋進行中的 state）。例外除了寫入 state，另經
  /// [FlutterError.reportError] 上報（非 `print`）：即使沒有任何
  /// `ref.listen` 監聽者，錯誤也不會靜默消失。
  Future<T?> _run<T>(Future<T> Function() action) async {
    if (_actionInFlight) {
      return null;
    }
    _actionInFlight = true;
    try {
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
            library: 'home_actions',
            context: ErrorDescription('首頁待辦動作失敗（state 已轉為 AsyncError）'),
          ),
        );
        state = AsyncError<void>(error, stackTrace);
        return null;
      }
    } finally {
      _actionInFlight = false;
    }
  }
}
