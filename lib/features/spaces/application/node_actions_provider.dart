import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/core/database/tables/enums.dart';
import 'package:my_home_inventory/features/spaces/data/node_repository_providers.dart';
import 'package:my_home_inventory/features/spaces/domain/space_template_data.dart';
import 'package:my_home_inventory/features/trash/data/trash_repository_providers.dart';

/// 節點動作（新增空間／改名／搬移／刪除子樹／搬出物品）的單一入口。
///
/// 分層規則：Widget 一律經由此 notifier 操作 repository，不得直接呼叫。
/// 每個動作執行期間 state 為 `AsyncLoading`；成功轉為 `AsyncData(null)`；
/// 例外轉為 `AsyncError`（不吞錯，UI 以 `ref.listen` 呈現 SnackBar），
/// 同時以回傳值告知命令式呼叫端成敗。例外另經
/// [FlutterError.reportError] 上報，確保沒有監聽者時錯誤仍可見。
///
/// 並發規則：動作不可並發。UI 端的命名對話框、範本選擇 sheet、
/// 刪除確認與位置選擇器皆為 modal 序列流程（一次只有一個動作在跑），
/// 以此保證 state 的 Loading→Data/Error 轉移不交錯。
final nodeActionsProvider = AsyncNotifierProvider<NodeActionsNotifier, void>(
  NodeActionsNotifier.new,
);

final class NodeActionsNotifier extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  /// 以 8 大範本之一建立根層空間：`icon_name`／`color_hex` 取自範本。
  Future<bool> createSpace(String name, TemplateType templateType) {
    return _run(() async {
      final SpaceTemplateData template = spaceTemplateDataFor(templateType);
      await ref
          .read(nodeRepositoryProvider)
          .createSpace(
            name,
            templateType,
            iconName: template.iconName,
            colorHex: template.colorHex,
          );
    });
  }

  /// 於 [parentId] 下建立容器（容器內容頁「新增容器」入口；名稱 trim 後
  /// 不得空白，違者 ArgumentError 且 state 轉為 AsyncError）。
  Future<bool> createContainer(
    String parentId,
    String name,
    TemplateType templateType,
  ) {
    return _run(() async {
      final SpaceTemplateData template = spaceTemplateDataFor(templateType);
      await ref
          .read(nodeRepositoryProvider)
          .createContainer(
            parentId,
            name,
            templateType,
            iconName: template.iconName,
            colorHex: template.colorHex,
          );
    });
  }

  /// 改名（子樹 FTS 麵包屑由 repository 一併刷新）。
  Future<bool> renameNode(String nodeId, String name) {
    return _run(
      () => ref.read(nodeRepositoryProvider).renameNode(nodeId, name),
    );
  }

  /// 搬移節點至 [newParentId]（null = 根層；空間僅能位於根層）。
  Future<bool> moveNode(String nodeId, String? newParentId) {
    return _run(
      () => ref.read(nodeRepositoryProvider).moveNode(nodeId, newParentId),
    );
  }

  /// 軟刪除子樹（移至最近刪除；`delete_batch_id` 整批還原由
  /// TrashRepository 提供）。
  Future<bool> deleteSubtree(String nodeId) {
    return _run(
      () => ref.read(trashRepositoryProvider).softDeleteSubtree(nodeId),
    );
  }

  /// 把 [fromNodeId] 子樹內所有作用中物品搬平到 [toNodeId]。
  Future<bool> moveItemsAway({
    required String fromNodeId,
    required String toNodeId,
  }) {
    return _run(
      () => ref
          .read(nodeRepositoryProvider)
          .moveItemsAway(fromNodeId: fromNodeId, toNodeId: toNodeId),
    );
  }

  /// 統一執行殼：AsyncLoading → 動作 → AsyncData / AsyncError。
  ///
  /// 例外除了寫入 state，另經 [FlutterError.reportError] 上報（非
  /// `print`）：即使沒有任何 `ref.listen` 監聽者，錯誤也不會靜默消失。
  Future<bool> _run(Future<void> Function() action) async {
    state = const AsyncLoading<void>();
    try {
      await action();
      state = const AsyncData<void>(null);
      return true;
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'node_actions',
          context: ErrorDescription('節點動作失敗（state 已轉為 AsyncError）'),
        ),
      );
      state = AsyncError<void>(error, stackTrace);
      return false;
    }
  }
}
