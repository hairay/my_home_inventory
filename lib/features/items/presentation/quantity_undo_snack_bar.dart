import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/features/items/application/quick_quantity_provider.dart';
import 'package:my_home_inventory/features/items/domain/quantity_change.dart';
import 'package:my_home_inventory/features/items/presentation/add_lot_sheet.dart';

/// Undo SnackBar 的持續時間（M2）：比 Flutter 預設 4 秒多 1 秒，給
/// 使用者更充裕的 Undo 時間。
const Duration kUndoSnackBarDuration = Duration(seconds: 5);

/// 顯示「已異動＋復原」SnackBar：Undo 經 [QuickQuantityNotifier.undo]
/// 還原（repository 以 note 為 `undo` 的 `ADJUST` 紀錄還原數量，保留
/// 稽核軌跡）。還原失敗（例如批次已不存在）時另顯示失敗 SnackBar。
///
/// 呼叫端（快速 −／＋、批次 −／＋／用完）在 await 動作完成後呼叫本
/// 函式；messenger 與 ProviderContainer 皆於呼叫當下取得，不受列
/// widget 因資料流重建而卸載影響。
void showQuantityChangeSnackBar(
  BuildContext context, {
  required QuantityChange change,
  required String message,
}) {
  showQuantityChangeSnackBarOn(
    ScaffoldMessenger.of(context),
    ProviderScope.containerOf(context, listen: false),
    change: change,
    message: message,
  );
}

/// [showQuantityChangeSnackBar] 的低階版本：messenger 與 container 由
/// 呼叫端**在 await 之前**取得後傳入。
///
/// 供「動作完成後列會從清單消失」的場景（如首頁待辦卡片左滑用完）：
/// SnackBar 需在卡片 widget 可能已卸載後顯示，不能再從 context 查找。
void showQuantityChangeSnackBarOn(
  ScaffoldMessengerState messenger,
  ProviderContainer container, {
  required QuantityChange change,
  required String message,
}) {
  messenger.showSnackBar(
    SnackBar(
      key: const Key('undo_snackbar'),
      duration: kUndoSnackBarDuration,
      content: Text(message),
      action: SnackBarAction(
        key: const Key('undo_action'),
        label: '復原',
        onPressed: () async {
          final bool undone = await container
              .read(quickQuantityProvider.notifier)
              .undo(change);
          if (!undone) {
            messenger.showSnackBar(
              const SnackBar(
                key: Key('undo_failed_snackbar'),
                duration: kUndoSnackBarDuration,
                content: Text('還原失敗，批次可能已不存在'),
              ),
            );
          }
        },
      ),
    ),
  );
}

/// 物品沒有任何批次時的引導 SnackBar：說明「尚無批次」並提供
/// 「新增批次」動作（**不自動建立批次**，PRD §3.3）。動作開啟該物品的
/// 新增批次表單。持續時間與 Undo SnackBar 一致。
void showNoLotSnackBar(BuildContext context, {required String itemId}) {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    SnackBar(
      key: const Key('no_lot_snackbar'),
      duration: kUndoSnackBarDuration,
      content: const Text('尚無批次'),
      action: SnackBarAction(
        key: const Key('no_lot_add_lot_action'),
        label: '新增批次',
        onPressed: () {
          if (context.mounted) {
            showAddLotSheet(context, itemId: itemId);
          }
        },
      ),
    ),
  );
}
