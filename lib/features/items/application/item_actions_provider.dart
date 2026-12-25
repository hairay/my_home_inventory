import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:my_home_inventory/core/database/app_database.dart';
import 'package:my_home_inventory/features/items/data/item_repository_providers.dart';
import 'package:my_home_inventory/features/items/domain/lot_draft.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';

/// 物品／批次動作（新增物品、新增批次、批次用完、批次調整）的單一入口。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// **並發規則：動作不可並發**——表單（新增物品／新增批次 sheet）為 modal
/// 序列流程、批次列的 −／＋／用完在動作完成前不重複觸發，以此保證
/// state 的 Loading→Data/Error 轉移不交錯。
///
/// 每個動作執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；
/// 例外轉為 `AsyncError`（不吞錯，UI 以 `ref.listen` 呈現 SnackBar）。
/// 數量類動作另回傳 [QuantityChange] 供呼叫端安排 Undo；例外同樣經
/// [FlutterError.reportError] 上報（library: `item_actions`）。
final itemActionsProvider = AsyncNotifierProvider<ItemActionsNotifier, void>(
  ItemActionsNotifier.new,
);

final class ItemActionsNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// 在 [nodeId] 內建立物品（名稱 trim 後不得空白；提醒天數限 1–30、
  /// 低庫存門檻不得為負，違者 [ArgumentError] 且不進交易）。[firstLot]
  /// 與物品於**同一交易**內建立（M5 全有或全無：批次建立失敗時物品也
  /// 不落庫，不產生孤兒物品）。
  /// 成功回傳新物品；失敗回傳 null（state 已轉為 AsyncError）。
  Future<Item?> createItem({
    required String nodeId,
    required String name,
    String? barcode,
    String? unit,
    String? notes,
    double? minQuantity,
    int? remindDaysBefore,
    LotDraft? firstLot,
  }) {
    return _run(
      () => ref
          .read(itemRepositoryProvider)
          .createItem(
            nodeId: nodeId,
            name: name,
            barcode: barcode,
            unit: unit,
            notes: notes,
            minQuantity: minQuantity,
            remindDaysBefore: remindDaysBefore,
            firstLot: firstLot,
          ),
    );
  }

  /// 為 [itemId] 新增一筆批次（數量須為正數、到期日可選）。
  /// 成功回傳新批次；失敗回傳 null（state 已轉為 AsyncError）。
  Future<ItemLot?> addLot(
    String itemId, {
    double quantity = 1,
    DateTime? expiryDate,
  }) {
    return _run(
      () => ref
          .read(itemRepositoryProvider)
          .addLot(itemId, quantity: quantity, expiryDate: expiryDate),
    );
  }

  /// 批次「用完」（= `markLotConsumed`）：把該批次數量設為 0。
  ///
  /// 成功回傳異動（供 Undo）；批次已為 0（no-op）或動作失敗回傳 null。
  Future<QuantityChange?> consumeLotAll(String lotId) {
    return _run<QuantityChange?>(
      () => ref.read(itemRepositoryProvider).markLotConsumed(lotId),
    );
  }

  /// 手動調整批次數量（不可為負）。previousQuantity 由 repository 於
  /// 交易內讀取（m3）。
  ///
  /// 成功回傳異動（供 Undo）；數量不合法或動作失敗回傳 null。
  Future<QuantityChange?> adjustLot(String lotId, double newQuantity) {
    return _run(
      () => ref
          .read(itemRepositoryProvider)
          .adjustLotQuantity(lotId, newQuantity),
    );
  }

  /// 統一執行殼：AsyncLoading → 動作 → AsyncData / AsyncError。
  ///
  /// 例外除了寫入 state，另經 [FlutterError.reportError] 上報（非
  /// `print`）：即使沒有任何 `ref.listen` 監聽者，錯誤也不會靜默消失。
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
          library: 'item_actions',
          context: ErrorDescription('物品動作失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return null;
    }
  }
}
